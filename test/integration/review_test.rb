require "test_helper"

class ReviewTest < ActionDispatch::IntegrationTest
  setup do
    @maker = person("maker", slack_id: "UMAKER", hackatime_uid: "42", email: "maker@example.com", birthday: "2010-05-05",
      address_line1: "15 Falls Road", city: "Shelburne", country: "US", postal_code: "05482", verification_status: "verified")
    @reviewer = person("rita", reviewer: true, slack_id: "URITA")
    @other = person("omar", reviewer: true)
    @admin = person("ada", admin: true)
    @project = ship(@maker, "Robot")
    @submission = @project.submissions.first
  end

  teardown { ApplicationController.define_method(:current_user, REAL_CURRENT_USER) }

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
    assert_select "form[action$='/pay']"
    shown = css_select("textarea[name=justification]").text
    post "#{path}/pay", params: { approved_hours: "3.5", note: "Trimmed idle time", justification: shown.strip.gsub("\n", "\r\n") }
    assert_redirected_to "/admin?tab=approved"
    assert @project.reload.fulfilled?
    text = @submission.reload.full_justification
    assert_nil @submission.justification, "unchanged text is generated again"
    [ "approved for 3.5 hours", "Hackatime tracked 4 hours, changed", "Clanker review by Rita Test (@/URITA)", "Works well",
      "Hackatime user ID: 42", "Hackatime projects: robot (2026-12-14 to", "Trimmed idle time", "Final check by Ada Test" ].each { |part| assert_includes text, part }
    get "/admin/submissions.csv?tab=paid"
    assert_includes response.body, "Works well"

    post "#{path}/send_back", params: { feedback: "too late" }
    assert_response :unprocessable_entity
    assert @project.reload.fulfilled?
  end

  test "an edited justification is kept, but needs the required lines" do
    @submission.approve!(by: @reviewer, hours: 4, feedback: "", analysis: "Good")
    as @admin
    post "#{path}/pay", params: { approved_hours: "4", justification: "Trust me" }
    assert_response :unprocessable_entity
    assert_includes response.body, "Trust me"
    edited = "Clanker review by Rita: good\nHackatime user ID: 42\nHackatime projects: robot"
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
    assert @submission.reload.approved?
  end

  test "$20 plans need 4 hours, except for projects shipped when it was 3" do
    assert_equal({ "claude_pro" => 4, "gemini_pro" => 4, "supergrok" => 6, "claude_max" => 20 },
      %w[claude_pro gemini_pro supergrok claude_max].index_with { |key| Plan.find(key).hours })
    old = ship(@maker, "Old", hours: 3)
    submission = old.submissions.first
    assert_not old.ready?
    assert_raises(Submission::Refused) { submission.approve!(by: @reviewer, hours: 3, feedback: "", analysis: "ok") }
    old.update!(three_hour_deal: true)
    assert old.ready?
    assert_equal 20, old.hours_needed_for(Plan.find("claude_max"))
    submission.reload.approve!(by: @reviewer, hours: 3, feedback: "", analysis: "ok")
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
    get "#{path}/hours"
    assert_includes response.body, "isn&#39;t linked"
  end

  test "asks Hackatime for the AI split in the form it understands" do
    asked = []
    client = Object.new
    client.define_singleton_method(:get) { |path, _token| asked << path; { "total_seconds" => path.include?("category") ? 900 : 3600 } }
    real = Providers.method(:hackatime)
    Providers.define_singleton_method(:hackatime) { client }
    @submission.update!(hackatime_projects: [ "my robot", "api" ], created_at: Time.utc(2026, 12, 20, 6))
    assert_equal({ total: 3600, ai: 900 }, Providers.hackatime_split(@submission))
    assert_includes asked.first, "/users/42/stats?total_seconds=true&filter_by_project=my%20robot,api&start_date=2026-12-14&end_date=2026-12-19T18%3A00%3A00-12%3A00"
    assert_includes asked.last, "filter_by_category=ai%20coding,browsing,meeting,communicating"
  ensure
    Providers.define_singleton_method(:hackatime, real) if real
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

  private

  def person(name, **attributes) = User.create!(hca_id: name, first_name: name.capitalize, last_name: "Test", **attributes)

  def ship(user, name, plan: "claude_pro", hours: 4)
    user.projects.create!(name: name, description: "A #{name}", repo_url: "https://example.com/#{name}", playable_url: "https://example.com/play",
      plan: plan, hackatime_projects: [ name.downcase ], tracked_seconds: hours * 3600).tap(&:ship!)
  end

  def path = "/admin/submissions/#{@submission.id}"
  def verdict(**changes) = { approved_hours: "4", analysis: "Works well", feedback: "Nice robot", **changes }

  def as(user)
    id = user&.id
    ApplicationController.define_method(:current_user) { @current_user ||= id && User.find(id) }
  end
end
