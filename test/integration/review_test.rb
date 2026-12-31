require "test_helper"

class ReviewTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    @maker = person("maker", slack_id: "UMAKER", hackatime_uid: "42", email: "maker@example.com", birthday: "2010-05-05",
      address_line1: "15 Falls Road", city: "Shelburne", country: "US", postal_code: "05482", verification_status: "verified")
    @reviewer = person("rita", reviewer: true, slack_id: "URITA")
    @other = person("omar", reviewer: true)
    @admin = person("ada", admin: true)
    @project = ship(@maker, "Robot")
    @submission = @project.submissions.first
    @elsewhere = elsewhere = []
    Ships.define_singleton_method(:entries) { elsewhere }
  end

  teardown do
    ApplicationController.define_method(:current_user, REAL_CURRENT_USER)
    Ships.define_singleton_method(:entries, REAL_ENTRIES)
  end

  REAL_ENTRIES = Ships.method(:entries)

  REAL_CURRENT_USER = ApplicationController.instance_method(:current_user)

  test "only reviewers and admins get in, and only admins get personal details" do
    [ nil, @maker ].each do |visitor|
      as visitor
      [ "/admin", path, "/admin/stats", "#{path}/readme" ].each { |page| get page; assert_response :not_found, page }
      post "#{path}/approve", params: verdict
      assert_response :not_found
      put "/admin/notes/user/#{@maker.id}", params: { note: "x" }
      assert_response :not_found
    end

    as @reviewer
    get path
    assert_response :success
    [ "maker@example.com", "Falls Road", "2010-05-05" ].each { |secret| assert_not_includes response.body, secret }
    [ "/admin/users", "/admin/submissions.csv" ].each { |page| get page; assert_response :not_found, page }
    get "/admin/stats"
    assert_response :success

    as @admin
    get path
    assert_includes response.body, "Falls Road"
    get "/admin/submissions.csv"
    assert_includes response.body, "maker@example.com"
  end

  test "approve, final check, paid" do
    as @reviewer
    post "#{path}/approve", params: verdict
    assert_redirected_to "/admin"
    assert @project.reload.approved?
    assert_equal "Nice robot", @project.review_note

    post "#{path}/pay", params: { approved_hours: "4" }
    assert_response :unprocessable_entity
    assert_not @project.reload.fulfilled?

    as @admin
    get path
    assert_select "form[action$='/pay']", 0
    post "#{path}/pay", params: { approved_hours: "4" }
    assert_response :unprocessable_entity
    post "#{path}/clear_fraud"
    get path
    assert_select "form[action$='/pay']"
    shown = css_select("textarea[name=justification]").text
    post "#{path}/pay", params: { approved_hours: "3.5", note: "Trimmed idle time", justification: shown.strip.gsub("\n", "\r\n") }
    assert_redirected_to "/admin?tab=approved"
    assert @project.reload.fulfilled?
    text = @submission.reload.full_justification
    assert_nil @submission.justification, "unchanged text is generated again"
    [ "approved for 3.5 hours", "Hackatime tracked 4 hours.", "Deflation justification: Deflated from 4h to 3.5h", "Specific technical features: Line following", "Clanker review by Rita Test (@/URITA)", "Works well",
      "Hackatime user ID: 42", "Hackatime projects: robot 12/14/2026-", "Trimmed idle time", "Final check by Ada Test" ].each { |part| assert_includes text, part }
    get "/admin/submissions.csv?tab=paid"
    assert_includes response.body, "Works well"

    post "#{path}/send_back", params: { feedback: "too late" }
    assert_response :unprocessable_entity
    assert @project.reload.fulfilled?
  end

  test "an edited justification is kept, but needs the required lines" do
    @submission.approve!(by: @reviewer, hours: 4, feedback: "", analysis: "Good", technical_features: FEATURES)
    as @admin
    post "#{path}/clear_fraud"
    post "#{path}/pay", params: { approved_hours: "4", justification: "Trust me" }
    assert_response :unprocessable_entity
    assert_includes response.body, "Trust me"
    edited = "Clanker review by Rita: good\nSpecific technical features: legs\nHackatime user ID: 42\nHackatime projects: robot"
    post "#{path}/pay", params: { approved_hours: "4", justification: edited }
    assert_equal edited, @submission.reload.full_justification
  end

  test "reviewers can't go over the tracked hours or under what the plan needs, and a refusal keeps their text" do
    as @reviewer
    [ "4.5", "3.9", "-1", "", "NaN", "lots" ].each do |hours|
      post "#{path}/approve", params: verdict(approved_hours: hours)
      assert_response :unprocessable_entity, hours
      assert_includes response.body, "Works well"
    end
    post "#{path}/approve", params: verdict(analysis: "")
    assert_response :unprocessable_entity
    assert @submission.reload.pending?
    as @admin
    post "#{path}/approve", params: verdict(approved_hours: "4.5")
    assert_response :unprocessable_entity
    post "#{path}/approve", params: verdict(approved_hours: "4.5", hours_reason: "Soldering on video")
    assert @submission.reload.approved?
  end

  test "$20 plans need 4 hours, except for projects shipped when it was 3" do
    assert_equal({ "claude_pro" => 4, "gemini_pro" => 4, "supergrok" => 6, "claude_max" => 20 },
      %w[claude_pro gemini_pro supergrok claude_max].index_with { |key| Plan.find(key).hours })
    old = ship(@maker, "Old", hours: 3)
    submission = old.submissions.first
    assert_not old.ready?
    assert_raises(Submission::Refused) { submission.approve!(by: @reviewer, hours: 3, feedback: "", analysis: "ok", technical_features: FEATURES) }
    old.update!(three_hour_deal: true)
    assert old.ready?
    assert_equal 20, old.hours_needed_for(Plan.find("claude_max"))
    submission.reload.approve!(by: @reviewer, hours: 3, feedback: "", analysis: "ok", technical_features: FEATURES)
    assert submission.approved?
  end

  test "sent back, shipped again as a new submission, with its history" do
    as @reviewer
    post "#{path}/send_back", params: { feedback: "" }
    assert_response :unprocessable_entity
    post "#{path}/send_back", params: { feedback: "Add a README" }
    assert_not @project.reload.shipped?
    post "#{path}/approve", params: verdict
    assert_response :unprocessable_entity

    as @maker
    get "/projects"
    assert_includes response.body, "Add a README"

    @project.ship!
    again = @project.submissions.order(:id).last
    assert_not_equal @submission, again
    as @reviewer
    get "/admin?again=1"
    assert_includes response.body, "You sent this back before"
    get "/admin/submissions/#{again.id}"
    assert_includes response.body, "Shipped again"
    assert_includes response.body, "Add a README"
    assert_raises(ActiveRecord::RecordNotUnique) { Project.transaction(requires_new: true) { @project.ship! } }
  end

  test "the new project page opens, and reloading a refused edit goes back to the form" do
    as @maker
    get "/projects/new"
    assert_response :success
    assert_select "input[type=submit][value=?]", "I'm building this!"
    get "/projects/#{@project.id}"
    assert_redirected_to "/projects/#{@project.id}/edit"
  end

  test "rejected for good can't be edited or shipped" do
    as @reviewer
    post "#{path}/send_back", params: { feedback: "Copied", for_good: "1" }
    assert @project.reload.rejected_for_good?
    as @maker
    get "/projects/#{@project.id}/edit"
    assert_redirected_to "/projects"
    post "/projects/#{@project.id}/ship", params: { project: { description: "x" } }
    assert_redirected_to "/projects"
    assert_not @project.reload.shipped?
    get "/projects"
    assert_includes response.body, "Copied"
  end

  test "second review is for admins until it's returned" do
    as @reviewer
    post "#{path}/escalate", params: { note: "" }
    assert_response :unprocessable_entity
    post "#{path}/escalate", params: { note: "Odd commits" }
    assert_redirected_to "/admin"
    post "#{path}/approve", params: verdict
    assert_response :unprocessable_entity
    post "#{path}/return_to_queue"
    assert_response :unprocessable_entity
    assert @submission.reload.escalated?
    get "/admin?tab=second"
    assert_includes response.body, "Odd commits"
    as @admin
    post "#{path}/return_to_queue"
    as @reviewer
    post "#{path}/approve", params: verdict
    assert @submission.reload.approved?
  end

  test "nobody reviews their own project, or sees what others wrote about it" do
    project = ship(@reviewer, "Mine")
    mine = project.submissions.first
    mine.save_draft!(by: @other, hours: 4, feedback: "", analysis: "Secret draft")
    mine.escalate!(by: @other, note: "Secret reason")
    @reviewer.update!(review_notes: "Secret note")
    page = "/admin/submissions/#{mine.id}"
    as @reviewer
    [ page, "#{page}/github" ].each { |url| get url; assert_response :not_found }
    [ "approve", "claim", "draft", "escalate" ].each { |action| post "#{page}/#{action}", params: verdict; assert_response :not_found }
    get "/admin?tab=second"
    assert_includes response.body, "Mine"
    assert_not_includes response.body, "Secret"
    put "/admin/notes/user/#{@reviewer.id}", params: { note: "I am great" }
    assert_response :forbidden
    assert_raises(Submission::Refused) { mine.approve!(by: @reviewer, hours: 4, feedback: "", analysis: "x") }
    assert mine.reload.pending?
    as @admin
    get page
    assert_includes response.body, "Secret draft"
  end

  test "reviewers never see an email in place of a missing name, or screenshots of unshipped projects" do
    @maker.update!(first_name: nil, name: "Full Name")
    as @reviewer
    [ "/admin", path ].each do |url|
      get url
      assert_not_includes response.body, "Full Name"
      assert_not_includes response.body, "maker@example.com"
      assert_includes response.body, "UMAKER"
    end
    [ @project, ship(@maker, "Draft").tap { |project| project.submissions.destroy_all } ].zip([ :redirect, :not_found ]) do |project, expected|
      project.screenshot.attach(io: StringIO.new("\x89PNG\r\n\x1a\n".b), filename: "s.png", content_type: "image/png")
      get "/projects/#{project.id}/screenshot"
      assert_response expected
    end
  end

  test "claims: one holder, takeover, stale, release" do
    as @reviewer
    post "#{path}/claim"
    assert_equal({ "mine" => true, "holder" => nil }, response.parsed_body)
    as @other
    post "#{path}/claim"
    assert_equal({ "mine" => false, "holder" => "Rita" }, response.parsed_body)
    delete "#{path}/claim"
    assert_equal @reviewer, @submission.reload.claimed_by, "can't release someone else's"
    get "/admin/submissions/next"
    assert_redirected_to "/admin"
    post "#{path}/claim", params: { force: "true" }
    assert response.parsed_body["mine"]
    as @reviewer
    post "#{path}/heartbeat"
    assert_equal({ "mine" => false, "holder" => "Omar" }, response.parsed_body)
    travel 2.minutes do
      post "#{path}/claim"
      assert response.parsed_body["mine"]
      delete "#{path}/claim"
      assert_nil @submission.reload.claimed_by
    end
  end

  test "next goes by longest wait and remembers skips" do
    newer = ship(@maker, "Newer").submissions.first
    @submission.update!(created_at: 2.days.ago)
    as @reviewer
    get "/admin/submissions/next"
    assert_redirected_to path
    get "/admin/submissions/next?skip=#{@submission.id}"
    assert_redirected_to "/admin/submissions/#{newer.id}"
    get "/admin/submissions/next?skip=#{newer.id}"
    assert_redirected_to "/admin"
  end

  test "drafts, notes and the checklist are saved" do
    as @reviewer
    post "#{path}/draft", params: verdict(approved_hours: "3.2")
    assert @submission.reload.pending?
    assert_equal [ 3.2, "Works well" ], [ @submission.approved_hours, @submission.analysis ]
    as @maker
    get "/projects"
    assert_not_includes response.body, "Nice robot"
    as @reviewer
    put "#{path}/checklist", params: { items: [ 0, 2, 99 ] }
    assert_equal [ 0, 2 ], @submission.reload.checked_items
    put "/admin/notes/project/#{@project.id}", params: { note: "Watch this" }
    assert_equal "Watch this", @project.reload.review_notes
    assert_equal "note_updated", @submission.events.last.action
  end

  test "filters, search and every tab" do
    ship(@maker, "Kite", plan: "claude_max", hours: 21)
    as @admin
    get "/admin?q=kit"
    assert_select ".queue h3", text: "Kite", count: 1
    assert_select ".queue h3", count: 1
    get "/admin?plan=claude_pro&sort=most_hours"
    assert_select ".queue h3", text: "Robot"
    assert_select ".queue h3", count: 1
    Admin::SubmissionsController::TABS.each_key { |tab| get "/admin?tab=#{tab}"; assert_response :success }
  end

  test "panels show a readable problem" do
    as @reviewer
    get "#{path}/github"
    assert_response :success
    assert_includes response.body, "isn&#39;t a GitHub repo"
  end

  test "AI coding counts for a third, for the maker and the reviewer" do
    project = ship(@maker, "Bot", hours: 5, ai: 3)
    assert_equal [ 3.0, 75, false ], [ project.hours, project.percent, project.ready? ]
    bot = project.submissions.first
    assert_equal [ 5, 3, 3 ], [ bot.tracked_hours, bot.ai_hours, bot.counted_hours ]
    [ 5, 4, 3 ].each { |hours| assert_raises(Submission::Refused) { Submission.find(bot.id).approve!(by: @reviewer, hours: hours, feedback: "", analysis: "ok", technical_features: FEATURES) } }

    # Shipped before the rule: they get the plan, but only the counted hours are reported.
    project.update!(plan_by_tracked_hours: true)
    assert project.ready?
    bot = Submission.find(bot.id)
    assert_raises(Submission::Refused) { bot.approve!(by: @reviewer, hours: 5, feedback: "", analysis: "ok", technical_features: FEATURES) }
    bot.approve!(by: @reviewer, hours: 3, feedback: "", analysis: "ok", technical_features: FEATURES)
    assert_includes bot.full_justification, "Hackatime tracked 5 hours, including 3 hours of AI coding."
    assert_includes bot.full_justification, "Deflated from 5h to 3h. AI coding time counts for at most a third."
  end

  test "approving needs features, and unknown AI time needs an admin" do
    as @reviewer
    [ "", "React" ].each { |features| post "#{path}/approve", params: verdict(technical_features: features); assert_response :unprocessable_entity }
    @submission.update!(ai_seconds: nil)
    post "#{path}/approve", params: verdict
    assert_response :unprocessable_entity
    assert_includes response.body, "AI coding time unknown"
    as @admin
    post "#{path}/approve", params: verdict
    assert_response :unprocessable_entity
    post "#{path}/approve", params: verdict(hours_reason: "Commits show hand-written code")
    assert @submission.reload.approved?
  end

  test "a repo approved before, here or elsewhere, needs an explanation" do
    @elsewhere << Ships::Entry.new("Arcade", "example.com/robot", "UX", 7, "2026-01-01")
    as @reviewer
    get "#{path}/ships"
    assert_includes response.body, "Arcade"
    post "#{path}/approve", params: verdict
    assert_response :unprocessable_entity
    post "#{path}/approve", params: verdict(duplicate_reason: "New arm, 4 new hours")
    text = @submission.reload.full_justification
    [ "Approved elsewhere: Arcade: 7 hours", "Duplicate justification: New arm" ].each { |part| assert_includes text, part }

    copy = ship(@other, "Copy").submissions.first
    copy.update!(repo_url: "https://example.com/Robot/")
    copy.find_duplicates!
    assert_includes copy.approved_elsewhere, "Clanker project ##{@project.id}: 4.0 hours"
  end

  test "nothing gets through unchecked while Ships is down" do
    Ships.define_singleton_method(:entries) { raise Ships::Error, "Couldn't reach Ships." }
    as @reviewer
    post "#{path}/approve", params: verdict(duplicate_reason: "Looked fine")
    assert_response :unprocessable_entity
    assert_includes response.body, "Ships is down"
    as @admin
    post "#{path}/approve", params: verdict
    assert_response :unprocessable_entity
    post "#{path}/approve", params: verdict(duplicate_reason: "Searched Ships by hand: nothing")
    assert @submission.reload.approved?
  end

  test "after the deadline only projects that were sent back can ship" do
    fresh = @maker.projects.create!(name: "Late", repo_url: "https://example.com/late", plan: "claude_pro", hackatime_projects: [ "late" ], tracked_seconds: 4 * 3600)
    travel_to(Time.utc(2027, 1, 16, 11)) { assert_not fresh.too_late?, "still January 15 somewhere" }
    @submission.send_back!(by: @reviewer, feedback: "Add a README")
    travel_to(Time.utc(2027, 1, 16, 13)) do
      assert fresh.too_late?
      assert_not @project.reload.too_late?
      as @maker
      get "/projects/#{fresh.id}/ship"
      assert_redirected_to "/projects"
      post "/projects/#{fresh.id}/ship", params: { project: { description: "x" } }
      assert_not fresh.reload.shipped?
      get "/projects"
      assert_includes response.body, "Shipping closed on January 15"
      assert_select "a", text: "Ship it again", count: 1
    end
  end

  test "only people from 13 to 18 can ship" do
    { 12 => false, 13 => true, 18 => true, 19 => false }.each do |age, allowed|
      maker = User.find(@maker.id)
      maker.birthday = (age.years.ago.to_date - 1).iso8601
      assert_equal allowed, maker.valid?(:ship), "#{age}: #{maker.errors.full_messages}"
    end
  end

  test "reloading after a refusal goes back to the review" do
    as @reviewer
    get "#{path}/send_back"
    assert_redirected_to path
  end

  test "admins can find people who said they're stuck" do
    @maker.update!(welcome_survey: { "stuck" => "My robot won't turn" })
    as @admin
    get "/admin/users?stuck=1"
    assert_includes response.body, "My robot won&#39;t turn"
    assert_not_includes response.body, "Omar"
  end

  test "someone who turned 19 needs an explanation" do
    @maker.update!(birthday: 19.years.ago.to_date.iso8601)
    as @reviewer
    get path
    assert_select "textarea[name=age_reason]"
    post "#{path}/approve", params: verdict
    assert_response :unprocessable_entity
    post "#{path}/approve", params: verdict(age_reason: "Turned 19 after shipping")
    assert_includes @submission.reload.full_justification, "Age justification: Turned 19 after shipping"
  end

  test "the final check fills in what an older approval is missing" do
    @submission.update!(status: "approved", approved_hours: 4, analysis: "ok", reviewed_by: @reviewer, reviewed_at: Time.current)
    as @admin
    post "#{path}/clear_fraud"
    post "#{path}/pay", params: { approved_hours: "4" }
    assert_response :unprocessable_entity
    post "#{path}/pay", params: { approved_hours: "4", technical_features: FEATURES }
    assert @submission.reload.paid?
    get "/admin/submissions.csv?tab=paid"
    assert_includes response.body, "Specific technical features: Line following"
  end

  test "asks Hackatime for AI time, work dates and hours per project, once" do
    asked = []
    client = Object.new
    client.define_singleton_method(:get) do |path, _token|
      asked << path
      next { "data" => { "projects" => [ { "name" => "my robot", "total_seconds" => 9000 }, { "name" => "other", "total_seconds" => 50 } ] } } if path.include?("features=projects")
      path.include?("spans") ? { "spans" => [ { "start_time" => 1_797_422_400.5, "end_time" => 1_797_430_000.0 }, { "start_time" => 1_797_600_000, "end_time" => 1_797_681_600 } ] } : { "total_seconds" => 900 }
    end
    real = Providers.method(:hackatime)
    Providers.define_singleton_method(:hackatime) { client }
    @maker.update!(hackatime_token: "t")
    @submission.update!(ai_seconds: nil, hackatime_projects: [ "my robot", "api" ], created_at: Time.utc(2026, 12, 20, 6))
    as @reviewer
    2.times { get path; assert_response :success }
    assert_equal 4, asked.size
    assert_equal "/api/v1/users/my/stats?total_seconds=true&filter_by_project=my%20robot,api&filter_by_category=ai%20coding&start_date=2026-12-14&end_date=2026-12-19T18%3A00%3A00-12%3A00", asked.first
    assert_includes asked[2], "/users/my/heartbeats/spans?end_date=2026-12-20T06%3A00%3A00Z&project=api"
    assert_equal "/api/v1/users/my/stats?end_date=2026-12-20T06%3A00%3A00Z&features=projects&start_date=2026-12-14", asked.last
    assert_select ".review-side li", text: "my robot: 2.5 hours (2026-12-16 to 2026-12-19)"
    assert_select ".review-side li", text: "api: 0.0 hours (2026-12-16 to 2026-12-19)"
    assert_equal 900, @submission.reload.ai_seconds
    assert_equal [ "2026-12-16", "2026-12-19" ], @submission.work_dates["api"]
    assert_includes @submission.full_justification, "my robot 12/16/2026-12/19/2026, api 12/16/2026-12/19/2026"
    assert_nil Providers.hackatime_ai_seconds(@maker, [ "a,b" ]), "can't be looked up"
  ensure
    Providers.define_singleton_method(:hackatime, real) if real
  end

  test "demo links on blocked hosts can't ship" do
    { "https://x.streamlit.app" => true, "https://x.onrender.com/a" => true, "https://notonrender.com" => false, "https://x.vercel.app" => false }.each do |url, blocked|
      @project.playable_url = url
      @project.valid?(:ship)
      assert_equal blocked, @project.errors[:playable_url].any?, url
    end
  end

  test "READMEs are rendered from GitHub's JSON" do
    readme = <<~MD
      # Tiny dev

      **bold** <img width="5" src="pic.png" onerror="x()"> <script>alert(1)</script>

      | a | b |
      |---|---|
      | 1 | 2 |

      ```js
      let x = "<b>";
      ```

      [guide](guide.md) [root](/LICENSE) [bad](javascript:alert(1)) héllo
    MD
    html = Github.send(:render, { "path" => "docs/README.md", "content" => [ readme ].pack("m") }, "a/b")
    [ "Tiny dev</h1>", "<strong>bold</strong>", "<td>1</td>", "let x = \"&lt;b&gt;\";", "héllo", "https://raw.githubusercontent.com/a/b/HEAD/docs/pic.png",
      "https://github.com/a/b/blob/HEAD/docs/guide.md", "https://github.com/a/b/blob/HEAD/LICENSE" ].each { |part| assert_includes html, part }
    [ "<script", "onerror", "javascript:", "style=" ].each { |bad| assert_not_includes html, bad }

    plain = Github.send(:render, { "path" => "README.txt", "content" => [ "<b>hi" ].pack("m") }, "a/b")
    assert_equal "<pre>&lt;b&gt;hi</pre>", plain
  end

  test "READMEs are cleaned" do
    html = Github.send(:clean, <<~HTML, "a/b")
      <h1 onclick="x()">Hi</h1><script>alert(1)</script><a href="javascript:alert(1)">bad</a><a href="docs/x.md">ok</a>
      <a href="/javascript:alert(1)">sneaky</a><a href="//javascript:alert(1)">sneakier</a><img src="/data:text/html,x">
      <img src="shot.png" onerror="x()"><iframe src="https://evil.example"></iframe><form action="/admin"><input></form>
    HTML
    %w[<script onclick onerror href="javascript: src="data: <iframe <form <input].each { |bad| assert_not_includes html, bad }
    assert_includes html, "https://github.com/a/b/blob/HEAD/docs/x.md"
    assert_includes html, "https://raw.githubusercontent.com/a/b/HEAD/shot.png"
  end

  test "only real GitHub repos are looked up" do
    assert_equal "a/b.js", Github.repo_path("https://github.com/a/b.js.git")
    [ "https://evil.com/github.com/a/b", "https://github.com/a/..", "https://github.com/a", "https://github.com/a%2f/b", nil ].each do |url|
      assert_nil Github.repo_path(url), url.inspect
    end
  end

  test "only the maker and reviewers can watch a screen recording" do
    @submission.recording.purge
    as @reviewer

    post "#{path}/recording", params: { recording: upload("not a video", "a.txt", "text/plain") }
    assert_response :unprocessable_entity
    post "#{path}/recording", params: { recording: upload("not a video", "a.mp4", "video/mp4") }
    assert_response :unprocessable_entity
    post "#{path}/recording", params: { recording: "text" }
    assert_response :unprocessable_entity
    assert_not @submission.reload.recording.attached?
    post "#{path}/recording", params: { recording: upload(WEBM, "review.webm", "video/webm") }
    assert_response :no_content
    assert_equal "video/webm", @submission.reload.recording.content_type

    video = "/submissions/#{@submission.id}/recording"
    get video
    assert_response :redirect
    as @maker
    get video
    assert_response :not_found
    post "#{path}/recording", params: { recording: upload(WEBM, "review.webm", "video/webm") }
    assert_response :not_found

    as @reviewer
    post "#{path}/approve", params: verdict
    post "#{path}/recording", params: { recording: upload(WEBM, "review.webm", "video/webm") }
    assert_response :forbidden, "only admins change an approved one"
    as @maker
    get video
    assert_response :redirect
    get "/projects"
    assert_select "video[src^='#{video}']"
    as person("stranger")
    get video
    assert_response :not_found
  end

  test "the confirm window shows the DM that's then sent with the video, without deciding anything" do
    as @reviewer
    fields = verdict(feedback: "Nice <b>robot</b> & *arm*\nbye")
    post "#{path}/preview", params: fields.merge(decision: "approve"), headers: { "Accept" => "application/json" } # like verdict_controller.js
    assert_response :success
    assert_select ".dm b", text: "Robot"
    assert_select ".dm b", text: "robot", count: 0
    assert_select ".dm video"
    preview = css_select(".dm .kept").text
    assert @submission.reload.pending?
    assert_empty @submission.events
    assert_no_enqueued_jobs only: ReviewDmJob

    post "#{path}/preview", params: verdict(analysis: "", decision: "approve")
    assert_response :unprocessable_entity
    assert_equal "text/plain", response.media_type
    assert_includes response.body, "Write your analysis first"
    post "#{path}/preview", params: { decision: "send_back", feedback: "Copied", for_good: "1" }
    assert_includes response.body, "can&#39;t be changed or shipped again"
    assert_not @project.reload.rejected_for_good?

    with_slack do |sent|
      perform_enqueued_jobs(only: ReviewDmJob) { post "#{path}/approve", params: fields }
      assert_equal 1, sent.size
      id, text, video = sent.first
      assert_equal [ "UMAKER", "review.webm" ], [ id, video ]
      assert_includes text, "> Nice &lt;b&gt;robot&lt;/b&gt; &amp; *arm*\n> bye"
      assert_equal preview, Nokogiri::HTML.fragment(ApplicationController.helpers.slack_text(text)).text
      event = @submission.events.last
      assert event.dm_sent_at
      event.deliver_dm!
      assert_equal 1, sent.size, "never twice"
    end
  end

  test "a DM that didn't go out is shown and can be sent again" do
    as @reviewer
    with_slack(fail: "Slack said user_disabled") do
      perform_enqueued_jobs(only: [ ReviewDmJob, ReviewEmailJob ]) { with_loops(500) { post "#{path}/send_back", params: { feedback: "Add a README" } } }
    end
    assert @submission.reload.rejected?
    get "/admin?tab=sent_back"
    assert_includes response.body, "Not told yet"
    get path
    assert_includes response.body, "Slack said user_disabled"
    with_slack do |sent|
      perform_enqueued_jobs(only: ReviewDmJob) { post "#{path}/resend_dm" }
      assert_includes sent.first[1], "> Add a README"
      assert_no_enqueued_jobs(only: ReviewDmJob) { post "#{path}/resend_dm" }
    end
  end

  test "a verdict needs no recording, and the maker gets it by email too" do
    @submission.recording.purge
    as @reviewer
    with_loops do |sent|
      post "#{path}/preview", params: verdict(decision: "approve")
      assert_select ".dm video", 0
      assert_includes css_select(".dm").text, "3 to 5 working days"
      assert_not_includes css_select(".dm").text, "recorded"
      assert_empty sent

      perform_enqueued_jobs(only: ReviewEmailJob) { post "#{path}/approve", params: verdict(feedback: "Nice <b>robot</b>\r\n\r\nTry a claw next") }
      assert_equal 1, sent.size
      body = JSON.parse(sent.first.body)
      assert_equal [ "maker@example.com", false, "result-id" ], body.values_at("email", "addToAudience", "transactionalId")
      assert_equal "Robot passed its ship review!", body["dataVariables"]["subject"]
      assert_equal [ { "text" => "Nice &lt;b&gt;robot&lt;/b&gt;" }, { "text" => "Try a claw next" } ], body["dataVariables"]["feedback"]
      assert_match(/fraud review.*3 to 5 working days/, body["dataVariables"]["nextStep"])
      event = @submission.events.last
      assert_equal "review-#{event.id}", sent.first["Idempotency-Key"]
      assert event.email_sent_at
      event.deliver_email!
      assert_equal 1, sent.size, "never twice"
      assert_no_enqueued_jobs(only: ReviewEmailJob) { post "#{path}/resend_email" }
    end
    as @maker
    get "/projects"
    assert_select ".project", /passed its ship review!.*3 to 5 working days/m
    assert_select ".project", /Try a claw next/
  end

  test "an email that didn't go out doesn't undo the verdict, and can be sent again" do
    as @reviewer
    { 500 => "HTTP 500", 409 => "already got this email", nil => "Couldn&#39;t reach Loops" }.each do |code, message|
      submission = ship(@maker, "Boat-#{code}").submissions.first
      with_loops(code) { perform_enqueued_jobs(only: ReviewEmailJob) { post "/admin/submissions/#{submission.id}/send_back", params: { feedback: "Add a README" } } }
      assert submission.reload.rejected?
      get "/admin/submissions/#{submission.id}"
      assert_includes response.body, message
      assert_not_includes response.body, "maker@example.com"
      with_loops do |sent|
        perform_enqueued_jobs(only: ReviewEmailJob) { post "/admin/submissions/#{submission.id}/resend_email" }
        assert_equal "Boat-#{code} needs a few changes", JSON.parse(sent.first.body)["dataVariables"]["subject"]
      end
    end
  end

  test "makers approved before there were messages get told once, all with one button" do
    late = [ @submission, *%w[Boat Kite Paid].map { |name| ship(person("m-#{name}", email: "#{name}@example.com", slack_id: "U#{name}"), name).submissions.first } ]
    late.each do |submission|
      submission.approve!(by: @reviewer, hours: "4", **verdict.except(:approved_hours))
      submission.events.where(action: "approved").update_all(dm_text: nil)
    end
    late.last.update_columns(paid_at: Time.current)
    waiting = ship(person("m-new", slack_id: "UNEW"), "Waiting").submissions.first
    page = "/admin/submissions/untold"

    as @reviewer
    get page; assert_response :not_found
    assert_no_enqueued_jobs { post page }
    assert_response :not_found
    get "/admin"; assert_not_includes response.body, "never got a message"

    as @admin
    get "/admin"; assert_includes response.body, "3 approved makers"
    with_loops do |emails|
      with_slack do |dms|
        assert_no_enqueued_jobs { get page }
        previews = css_select(".dm .kept").map { |dm| dm.text.squish }
        assert_equal 3, previews.size
        assert_empty dms + emails

        2.times { post page } # Pressed twice before the first one starts
        perform_enqueued_jobs(only: TellApprovedMakersJob)
        assert_equal 3, dms.size
        assert_equal 3, emails.size
        assert_equal late.first(3).map { |submission| submission.user.slack_id }.sort, dms.map(&:first).sort
        assert_includes dms.first[1], "> Nice robot"
        assert_match(/3 to 5 working days/, dms.first[1])
        assert(late.first(3).all? { |submission| submission.events.find_by!(action: "approved").then { |event| event.dm_sent_at && event.email_sent_at } })

        assert_no_enqueued_jobs { post page }
        get page; assert_select "form[action='#{page}']", 0
      end
    end
    assert waiting.reload.pending?
  end

  test "one message that fails doesn't stop the others, and shows up to send again" do
    kite = ship(person("m-kite", email: "kite@example.com", slack_id: "UKITE"), "Kite").submissions.first
    [ @submission, kite ].each do |submission|
      submission.approve!(by: @reviewer, hours: "4", **verdict.except(:approved_hours))
      submission.events.where(action: "approved").update_all(dm_text: nil)
    end
    as @admin
    with_loops do |emails|
      with_slack(fail: "Slack said user_disabled") do
        perform_enqueued_jobs(only: TellApprovedMakersJob) { post "/admin/submissions/untold" }
      end
      assert_equal 2, emails.size
    end
    get "/admin/submissions/untold"
    assert_select ".flash li", 2
    with_slack do |dms|
      perform_enqueued_jobs(only: ReviewDmJob) { post "#{path}/resend_dm" }
      assert_equal 1, dms.size
    end
  end

  test "without Slack or Loops the confirm window says the maker won't hear about it" do
    as @reviewer
    post "#{path}/preview", params: { decision: "send_back", feedback: "Fix it" }
    assert_select ".flash", /isn't set up yet/
    @maker.update!(slack_id: nil, email: nil)
    with_loops { post "#{path}/preview", params: { decision: "send_back", feedback: "Fix it" } }
    assert_select ".flash", /They have no email address/
  end

  test "Claude's drafts are on one page, and only the card that was sent changes" do
    as @maker
    get "/admin/submissions/drafts"
    assert_response :not_found

    fix, good, unread, mine, held, second = %w[Fix Good Unread Mine Held Second].map { |name| ship(name == "Mine" ? @reviewer : @maker, name).submissions.first }
    back = { outcome: "rejected", feedback: "Your demo is a 404", reasoning: "The link is dead" }
    [ fix, mine, held ].each { |submission| submission.take_claude_review!(back) }
    good.take_claude_review!(outcome: "approved", technical_features: FEATURES, analysis: "Works", feedback: "Lovely", reasoning: "Solid", originality: "New")
    second.take_claude_review!(outcome: "manual_review", flag: "Unsure")
    held.claim!(@other)

    as @reviewer
    get "/admin"
    assert_select "a[href='/admin/submissions/drafts']", "Check Claude's drafts (2)"
    get "/admin/submissions/drafts"
    assert_equal [ "Fix" ], css_select(".draft > div > h3").map(&:text)
    assert_select ".draft form[action='/admin/submissions/#{fix.id}/send_back'] textarea", /Your demo is a 404/
    assert_select "input[value=Approve]", 0
    get "/admin/submissions/drafts?outcome=approved"
    assert_equal [ "Good" ], css_select(".draft > div > h3").map(&:text)
    assert_select "input[name=approved_hours][value='4.0']"
    assert_select "input[value='Send back']", 0
    ids = css_select("[id]").map { |element| element["id"] }
    assert_equal ids.uniq, ids

    frame = ->(submission) { { "Turbo-Frame" => "draft_submission_#{submission.id}" } }
    post "/admin/submissions/#{good.id}/approve", params: verdict(analysis: "", feedback: "Typed"), headers: frame[good]
    assert_response :unprocessable_entity
    assert_select "turbo-frame#draft_submission_#{good.id} .flash", /Write your analysis first/
    assert_select "textarea[name=feedback]", /Typed/
    assert good.reload.pending?

    assert_enqueued_with(job: ReviewEmailJob) { post "/admin/submissions/#{good.id}/approve", params: verdict, headers: frame[good] }
    assert_response :success
    assert_select "turbo-frame#draft_submission_#{good.id} .flash", /Approved: Good/
    assert_enqueued_with(job: ReviewDmJob) { post "/admin/submissions/#{fix.id}/send_back", params: { feedback: "Fix the link" }, headers: frame[fix] }
    assert_equal [ "rejected", "Fix the link", @reviewer ], [ fix.reload.status, fix.feedback, fix.reviewed_by ]
    assert unread.reload.pending?
    get "/admin/submissions/drafts"
    assert_includes response.body, "All done!"
  end

  test "an approved project is pending fraud and pending fulfillment until an admin does both" do
    as @reviewer
    post "#{path}/clear_fraud"
    assert_response :unprocessable_entity
    post "#{path}/approve", params: verdict
    post "#{path}/clear_fraud"
    assert_response :unprocessable_entity
    flags = -> { get path; css_select(".review-bar .tag").map(&:text) }
    as @admin
    assert_equal [ "Approved", "Pending fraud", "Pending fulfillment" ], flags.call
    %w[fraud approved].each { |tab| get "/admin?tab=#{tab}"; assert_select ".queue h3", text: "Robot" }
    post "#{path}/clear_fraud"
    assert_equal [ "Approved", "Pending fulfillment" ], flags.call
    get "/admin?tab=fraud"
    assert_select ".queue h3", 0
    post "#{path}/pay", params: { approved_hours: "4" }
    assert_equal [ "Paid" ], flags.call
  end

  test "Slack gets the text and the video as one message" do
    calls = []
    stubs = { call: SlackBot.method(:call).unbind, put_file: SlackBot.method(:put_file).unbind }
    SlackBot.define_singleton_method(:configured?) { true }
    SlackBot.define_singleton_method(:call) { |method, **params| calls << [ method, params ]; { "channel" => { "id" => "D1" }, "upload_url" => "https://files.slack.com/x", "file_id" => "F1" } }
    SlackBot.define_singleton_method(:put_file) { |url, file| calls << [ url, file.size ] }
    SlackBot.dm("U1", "Hi", video: @submission.recording)
    assert_equal [ [ "conversations.open", { users: "U1" } ], [ "files.getUploadURLExternal", { filename: "review.webm", length: WEBM.bytesize } ],
      [ "https://files.slack.com/x", WEBM.bytesize ],
      [ "files.completeUploadExternal", { channel_id: "D1", initial_comment: "Hi", files: [ { id: "F1", title: "Your review" } ].to_json } ] ], calls
  ensure
    stubs.each { |name, method| SlackBot.define_singleton_method(name, method.bind(SlackBot)) }
    SlackBot.define_singleton_method(:configured?) { token.present? }
  end

  test "only recordings may be big" do
    app = RequestSizeLimit.new(->(_) { [ 200, {}, [] ] })
    status = ->(path, size) { app.call("PATH_INFO" => path, "CONTENT_LENGTH" => size.to_s).first }
    assert_equal [ 200, 413, 413, 200 ], [ status.call("/admin/submissions/1/recording", 80.megabytes), status.call("/admin/submissions/1/recording", 95.megabytes),
      status.call("/projects", 9.megabytes), status.call("/projects", 5.megabytes) ]
  end

  # Tests normally skip CSRF checks, but browsers don't: every button has to work with the token its form has.
  test "every review button works with CSRF protection on" do
    ActionController::Base.allow_forgery_protection = true
    as @reviewer
    %w[draft send_back approve].each do |action|
      submission = ship(@maker, "Button-#{action}").submissions.first
      get "/admin/submissions/#{submission.id}"
      form = css_select("form[action$='/approve']").first
      button = form.css("input[type=submit]").find { |input| (input["formaction"] || form["action"]).end_with?("/#{action}") }
      post button["formaction"] || form["action"], params: verdict(authenticity_token: form.at_css("input[name=authenticity_token]")["value"])
      assert_response :redirect, action
    end
  ensure
    ActionController::Base.allow_forgery_protection = false
  end

  FEATURES = "Line following with PID, Bluetooth remote".freeze

  private

  def person(name, **attributes) = User.create!(hca_id: name, first_name: name.capitalize, last_name: "Test", **attributes)

  def ship(user, name, plan: "claude_pro", hours: 4, ai: 0)
    user.projects.create!(name: name, description: "A #{name}", repo_url: "https://example.com/#{name}", playable_url: "https://example.com/play",
      plan: plan, hackatime_projects: [ name.downcase ], tracked_seconds: hours * 3600, ai_seconds: ai * 3600).tap do |project|
      project.ship!
      record(project.submissions.first)
    end
  end

  WEBM = "\x1A\x45\xDF\xA3\x9F\x42\x86\x81\x01\x42\xF7\x81\x01\x42\xF2\x81\x04\x42\xF3\x81\x08\x42\x82\x84webm V_VP9".b.freeze
  def record(submission) = submission.recording.attach(io: StringIO.new(WEBM), filename: "review.webm", content_type: "video/webm")

  def upload(content, name, type)
    file = Tempfile.new([ "upload", File.extname(name) ], binmode: true).tap { |f| f.write(content); f.rewind }
    Rack::Test::UploadedFile.new(file.path, type, true, original_filename: name)
  end

  # Collects the emails instead of sending them. code: what Loops answers, nil if it can't be reached.
  def with_loops(code = 200)
    sent = []
    real = { setting: Loops.method(:setting), perform: Loops.method(:perform) }
    Loops.define_singleton_method(:setting) { |name| { api_key: "test-key", review_result_id: "result-id" }[name] }
    Loops.define_singleton_method(:perform) do |request|
      sent << request
      raise Loops::Error, "Couldn't reach Loops" unless code
      Net::HTTPResponse::CODE_TO_OBJ[code.to_s].new("1.1", code.to_s, "")
    end
    yield sent
  ensure
    real.each { |name, method| Loops.define_singleton_method(name, method) }
  end

  # Collects the DMs instead of sending them. fail: what Slack answers.
  def with_slack(fail: nil)
    sent = []
    real = SlackBot.method(:dm)
    SlackBot.define_singleton_method(:dm) { |id, text, video: nil| fail ? raise(SlackBot::Error, fail) : sent << [ id, text, video&.filename.to_s ] }
    yield sent
  ensure
    SlackBot.define_singleton_method(:dm, real)
  end

  def path = "/admin/submissions/#{@submission.id}"
  def verdict(**changes) = { approved_hours: "4", technical_features: FEATURES, analysis: "Works well", feedback: "Nice robot", **changes }

  def as(user)
    id = user&.id
    ApplicationController.define_method(:current_user) { @current_user ||= id && User.find(id) }
  end
end
