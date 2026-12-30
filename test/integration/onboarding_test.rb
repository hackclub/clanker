require "test_helper"

# The step-by-step guide a new person sees on /projects.
class OnboardingTest < ActionDispatch::IntegrationTest
  REAL_CURRENT_USER = ApplicationController.instance_method(:current_user)

  setup do
    @maker = id = User.create!(hca_id: "maker", first_name: "Maker", last_name: "Test")
    ApplicationController.define_method(:current_user) { @current_user ||= User.find(id.id) }
  end

  teardown { ApplicationController.define_method(:current_user, REAL_CURRENT_USER) }

  test "someone new starts by naming a project, right on the page" do
    get "/projects"
    assert_step 1, "Pick something you'll be proud of"
    assert_select ".steps .current form[action='/projects']" do
      assert_select "[name='project[name]']"
      assert_select "[name='project[plan]']"
    end
    assert_select "a[href='/hackatime/connect']", 0, "one thing at a time"

    post "/projects", params: { project: { name: "Robot", plan: "claude_pro" } }
    follow_redirect!
    assert_step 2, "Set up Hackatime"
    assert_select "h2", "Let's build Robot"
    assert_select ".steps .current a[href='/hackatime/connect'][data-turbo=false]"
    assert_select ".steps .current .on-phone"
  end

  test "help links go to the channel, and to joining the Slack for people who aren't in it" do
    channel, join = "a[href='https://hackclub.slack.com/archives/C09M5FNQN0Y']", "a[href='https://hackclub.com/slack']"
    get "/projects"
    assert_select "main #{channel}", "#clankers"
    assert_select "main #{join}", "join here"
    assert_select ".menubar #{join}", 1
    @maker.update!(slack_id: "UMAKER")
    get "/projects"
    assert_select "main #{channel}", "#clankers"
    assert_select join, 0
    assert_select ".menubar #{channel}", 1
  end

  test "the Hackatime step has the setup video, starting at the part for their computer" do
    make_project
    { "Windows NT 10.0; Win64; x64" => 54, "Macintosh; Intel Mac OS X 10_15_7" => 219, "X11; Linux x86_64" => 378, "X11; CrOS x86_64 14541.0.0" => 557,
      "iPhone; CPU iPhone OS 18_0 like Mac OS X) Mobile/15E148 (" => 0, "Linux; Android 14; Pixel 8) Mobile (" => 0 }.each do |system, start|
      get "/projects?steps=all", headers: { "User-Agent" => "Mozilla/5.0 (#{system})" }
      video = css_select("iframe[name='hackatime-video']").first["src"]
      assert_includes video, "start=#{start}", system
      assert_includes response.headers["Content-Security-Policy"], "frame-src #{URI(video).origin}"
    end
    assert_select "a[target='hackatime-video']", 4
  end

  PHONE = { "User-Agent" => "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 Version/18.0 Mobile/15E148 Safari/604.1" }.freeze

  test "a phone can name a project, then gets a link to send to a computer" do
    @maker.update!(email: "maker+1@example.com")
    get "/projects", headers: PHONE
    assert_step 1, "Pick something you'll be proud of"

    make_project(name: "Robot & Co")
    stub(Loops, :on?, ->(_) { false }) { get "/projects", headers: PHONE }
    assert_response :success
    assert_select ".steps", 0
    assert_select "[data-controller=share][data-share-url-value='http://www.example.com/continue']" do
      assert_select "button[data-action='share#send']"
      assert_select "a.ph-no-capture[href^='mailto:maker%2B1%40example.com?subject=Finish%20setting%20up%20Robot%20%26%20Co&body=']"
      assert_select "code", "www.example.com/continue"
    end
    assert_select "a[href^='https://auth.hackclub.com/portal/verify']"
    assert_select "a.btn[href='/hackatime/connect']", 0
    assert_select "a[href='/hackatime/connect'][data-turbo=false]"

    get "/projects?steps=all", headers: PHONE
    assert_step 2, "Set up Hackatime"
    get "/projects"
    assert_step 2, "Set up Hackatime"
  end

  test "a phone gets the link emailed to the address on their account, and nowhere else" do
    @maker.update!(email: "maker@example.com")
    make_project
    sent, events = [], []
    capture = ->(**event) { events << event }
    with_loops(200, sent) do
      get "/projects", headers: PHONE
      assert_select "form[action='/continue'][method=post] button", "Email me the link"
      assert_select "b.ph-no-capture", "maker@example.com"
      assert_select "button[data-action='share#send']", "Send it another way"
      assert_select "a[href^='mailto:']", 0

      stub(PostHog, :capture, capture) { post "/continue", params: { email: "someone@else.com" }, headers: PHONE }
    end
    assert_redirected_to "/projects"
    assert_match "Sent!", flash[:notice]

    assert_equal 1, sent.size
    assert_equal "Bearer test-key", sent.first["Authorization"]
    assert_equal({ "transactionalId" => "test-id", "email" => "maker@example.com", "addToAudience" => false,
      "dataVariables" => { "projectName" => "Robot", "planName" => "Claude Pro" } }, JSON.parse(sent.first.body))
    assert_equal [ "computer_link_sent" ], events.map { |event| event[:event] }
    assert_no_match "maker@example.com", events.to_s
  end

  test "an email that doesn't send says so, and the other ways still work" do
    @maker.update!(email: "maker@example.com")
    make_project
    [ 400, 401, 404, 429, 500, nil ].each do |code|
      with_loops(code, []) do
        post "/continue", headers: PHONE
        assert_redirected_to "/projects"
        assert_nil flash[:notice], code.to_s
        assert_match "didn't send", flash[:alert], code.to_s
        get "/projects", headers: PHONE
        assert_select "button[data-action='share#send']"
      end
    end
  end

  test "no email goes out without an account, a project or an address" do
    sent = []
    with_loops(200, sent) do
      post "/continue"
      make_project
      post "/continue" # their account has no email
      get "/projects", headers: PHONE
      assert_select "form[action='/continue']", 0
      ApplicationController.define_method(:current_user) { nil }
      post "/continue"
      assert_redirected_to "/start"
    end
    assert_empty sent
  end

  ADDRESS = { address_line1: "15 Falls Road", city: "Shelburne", postal_code: "05482", country: "US" }.freeze

  test "a phone only asks for the age check and address when they're still needed" do
    make_project
    { "needs_submission" => 1, "pending" => 0, "verified" => 0, "ineligible" => 0 }.each do |status, links|
      @maker.update!(verification_status: status)
      get "/projects", headers: PHONE
      assert_select "a[href^='https://auth.hackclub.com/portal/verify']", links, status
      assert_select "a[href^='https://auth.hackclub.com/portal/address']", (status == "ineligible" ? 0 : 1), status
    end
    @maker.update!(verification_status: "needs_submission", **ADDRESS)
    get "/projects", headers: PHONE
    assert_select "a[href^='https://auth.hackclub.com/portal/address']", 0
  end

  test "a phone with Hackatime linked can still pick a project, and see its hours" do
    link_hackatime
    project = make_project
    with_hackatime({}) { get "/projects", headers: PHONE }
    assert_select "[data-controller=share]"
    assert_select "a[href='/hackatime/connect']", 0
    with_hackatime("robot" => 7200) { get "/projects", headers: PHONE }
    assert_step 3, "Start coding"
    project.update!(hackatime_projects: [ "robot" ], tracked_seconds: 7200, synced_at: Time.current)
    get "/projects", headers: PHONE
    assert_step 4, "Build for 4 hours"
  end

  test "the link from the phone goes to logging in, or straight on if they already are" do
    get "/continue"
    assert_redirected_to "/projects"
    ApplicationController.define_method(:current_user) { nil }
    get "/continue"
    assert_select "h2", "Welcome back!"
    assert_select "a[href='/auth/hackclub'][data-turbo=false]"
    assert_select ".flash", 0
    get "/continue", headers: PHONE
    assert_select ".flash", /for your computer/
  end

  test "someone who linked Hackatime first still gets asked for a project" do
    link_hackatime
    get "/projects"
    assert_step 1, "Pick something you'll be proud of"
    assert_select ".steps li.done h3", /Set up Hackatime/
  end

  test "waits until Hackatime sees some coding, then one press picks it" do
    link_hackatime
    project = make_project
    with_hackatime({}) { get "/projects" }
    assert_step 3, "Start coding"
    assert_includes response.body, "Nothing from Hackatime yet"

    with_hackatime("cat-site" => 600, "robot" => 7200) do
      get "/projects"
      assert_equal %w[robot cat-site], css_select(".steps .current [name='project[hackatime_projects][]']").map { |field| field["value"] }

      patch "/projects/#{project.id}", params: { project: { hackatime_projects: [ "robot" ] } }
      follow_redirect!
    end
    assert_step 4, "Build for 4 hours"
    assert_equal [ "robot" ], project.reload.hackatime_projects
    assert_includes response.body, "Your hours are being counted now."
    assert_select ".steps .current .meter"
  end

  test "says so when Hackatime can't be reached, instead of claiming it saw nothing" do
    link_hackatime
    make_project
    with_hackatime(OauthClient::Error) { get "/projects" }
    assert_response :success
    assert_step 3, "Start coding"
    assert_includes response.body, "We couldn't reach Hackatime"
    assert_not_includes response.body, "Nothing from Hackatime yet"
  end

  test "while building, lists what shipping needs and what's done" do
    link_hackatime
    make_project(hackatime_projects: [ "robot" ], tracked_seconds: 3600, synced_at: Time.current, repo_url: "https://github.com/maker/robot")
    get "/projects"
    assert_step 4, "Build for 4 hours"
    assert_equal [ "A public repo with a README" ], css_select(".ready li.done span:last-child").map { |item| item.text.strip }
    assert_select ".ready a[href^='https://auth.hackclub.com/portal/verify']"

    assert_select ".ready a[href^='https://auth.hackclub.com/portal/address']"

    @maker.update!(verification_status: "verified", **ADDRESS)
    get "/projects"
    assert_select ".ready li.done", 3
    assert_select "a[href^='https://auth.hackclub.com/portal/']", 0
  end

  test "the age check and address are asked for wherever a project can still ship" do
    link_hackatime
    project = make_project(hackatime_projects: [ "robot" ], tracked_seconds: 4 * 3600, ai_seconds: 0, synced_at: Time.current)
    asks = lambda do |count, message|
      get "/projects"
      %w[verify address].each { |page| assert_select "a[href^='https://auth.hackclub.com/portal/#{page}']", count, "#{message}: #{page}" }
    end
    asks.(1, "ready to ship")
    second = make_project
    asks.(1, "two projects")
    [ project, second ].each { |shipped| shipped.update!(shipped_at: Time.current) }
    asks.(0, "all shipped")
    second.update!(shipped_at: nil)
    @maker.update!(verification_status: "verified", **ADDRESS)
    asks.(0, "nothing missing")
  end

  test "coming back from the age check asks Hack Club Auth for the result" do
    link_hackatime
    make_project(hackatime_projects: [ "robot" ], tracked_seconds: 3600, synced_at: Time.current)
    identity = { "first_name" => "Maker", "last_name" => "Test", "verification_status" => "pending" }
    stub(Providers, :hack_club_identity, ->(_) { identity }) { get "/projects?refresh=identity" }
    assert_equal "pending", @maker.reload.verification_status
    assert_includes response.body, "in review, usually takes about a day"
  end

  test "a project can be named later" do
    get "/projects"
    assert_select ".steps .current form button[formnovalidate][name='project[name]'][value='My first project']", "I'm still deciding"
    # What a browser sends: the empty field, then the button that was pressed.
    post "/projects", params: "project[name]=&project[plan]=claude_pro&project[name]=My+first+project"
    assert_redirected_to "/projects"
    assert_equal "My first project", @maker.projects.sole.name
  end

  test "hours show minutes, what's left and when they were checked" do
    link_hackatime
    project = make_project(hackatime_projects: [ "robot" ], tracked_seconds: 4350, ai_seconds: 0, synced_at: Time.current)
    get "/projects"
    assert_select "p", /1h 12m of 4 hours, 2h 48m to go/
    assert_select "p", "Last checked: just now"
    { 4350 => /No new time yet/, 4380 => /No new time yet/, 5100 => /\A12m more since the last check!/ }.each do |seconds, message|
      with_hackatime("robot" => seconds) { post "/projects/sync" }
      assert_match message, flash[:notice], seconds.to_s
    end
    with_hackatime(OauthClient::Error) { post "/projects/sync" }
    assert_match "Couldn't reach Hackatime", flash[:alert]
    project.update!(tracked_seconds: 4 * 3600 - 1, synced_at: Time.current)
    get "/projects"
    assert_select "p", /3h 59m of 4 hours, 1m to go/
  end

  test "after shipping, says what happens next without asking for anything" do
    link_hackatime
    project = make_project(hackatime_projects: [ "robot" ], tracked_seconds: 4 * 3600, shipped_at: Time.current)
    get "/projects"
    assert_select ".project", /Now it's our turn!/
    assert_select ".project ol li", 4
    assert_select ".project ol", /about a week.*3 to 5 working days/m
    assert_select ".project ol", /month of Claude Pro/
    assert_select "form[action='/projects/sync']", 0
    project.update!(fulfilled_at: Time.current)
    get "/projects"
    assert_select ".project ol", 0
  end

  test "enough hours means it's time to ship" do
    link_hackatime
    project = make_project(hackatime_projects: [ "robot" ], tracked_seconds: 4 * 3600, ai_seconds: 0, synced_at: Time.current)
    get "/projects"
    assert_step 5, "Ship it"
    assert_select ".steps .current a[href='/projects/#{project.id}/ship'][data-turbo=false]"
  end

  test "coding on several days makes a streak" do
    link_hackatime
    project = make_project(hackatime_projects: [ "robot" ])
    travel_to Time.utc(2026, 12, 30, 20) do
      with_hackatime("robot" => 7200, days: { "2026-12-27" => 1200, "2026-12-28" => 3600, "2026-12-29" => 1199, "2026-12-30" => 2400 }) { get "/projects" }
      assert_select ".steps .current .streak", /3-day streak!.*Come back tomorrow to make it 4/m
      assert_select ".streak .week li", 7
      assert_select ".streak .week li.worked", 3
      get "/"
      assert_select ".nudge", /You're on a 3-day streak!/

      # Hackatime being down doesn't lose it, or bother anyone.
      project.update!(synced_at: 1.hour.ago)
      with_hackatime("robot" => 7300, days: OauthClient::Error) { get "/projects" }
      assert_select ".streak", /3-day streak/
      assert_select "[role=alert]", 0
    end
    # In Auckland it's already the 31st then.
    travel_to(Time.utc(2026, 12, 30, 20)) do
      project.update!(synced_at: Time.current)
      cookies[:tz] = "Pacific/Auckland"
      get "/projects"
      assert_select ".streak", /3-day streakBuild for 20 minutes today to make it 4/m
      cookies[:tz] = "Not/AZone"
      get "/projects"
      assert_select ".streak", /Today counts/
    end
    project.update!(shipped_at: Time.current)
    get "/projects"
    assert_select ".streak", 0
  end

  test "while they build, it's about the project and not only the hours" do
    link_hackatime
    project = make_project(name: Project::UNDECIDED, hackatime_projects: [ "robot" ], tracked_seconds: 60, ai_seconds: 0, synced_at: Time.current)
    get "/projects"
    assert_select "h2", "Let's build something"
    assert_select ".steps .current a[href='/projects/#{project.id}/edit']", "give it a name"
    project.update!(name: "Robot")
    { 600 => /one small thing working/, 2 * 3600 => /Show someone/, 3 * 3600 => /make it yours/, 4 * 3600 => /Would you show it to your friends/ }.each do |seconds, tip|
      project.update!(tracked_seconds: seconds, synced_at: Time.current)
      get "/projects"
      assert_select ".steps .current", tip
    end
  end

  test "a sent back project shows the note wherever it's fixed, with Edit first" do
    link_hackatime
    project = make_project(hackatime_projects: [ "robot" ], tracked_seconds: 5 * 3600, ai_seconds: 0, synced_at: Time.current)
    project.submissions.create!(name: "Robot", plan: "claude_pro", status: "rejected")
    project.update!(review_note: "Add a README.\nMake <b>the repo</b> public.")
    get "/projects"
    assert_equal [ "Edit", "Ship it again" ], css_select(".project .row a").map(&:text)
    with_hackatime("robot" => 5 * 3600) { get "/projects/#{project.id}/edit" }
    assert_equal "Add a README.\nMake <b>the repo</b> public.", css_select(".flash .kept").text
    project.update!(review_note: nil)
    with_hackatime("robot" => 5 * 3600) { get "/projects/#{project.id}/edit" }
    assert_select ".flash .kept", 0
  end

  test "the guide goes away after shipping, being sent back, or making a second project" do
    project = make_project(description: "A robot", repo_url: "https://example.com/robot", playable_url: "https://example.com/play",
      hackatime_projects: [ "robot" ], tracked_seconds: 4 * 3600, ai_seconds: 0)
    project.ship!
    assert_plain_cards
    project.update!(shipped_at: nil, review_note: "Add a README.")
    assert_plain_cards
    assert_includes response.body, "Add a README."
    project.destroy!
    make_project
    get "/projects"
    assert_select ".steps"
    make_project(name: "Second")
    assert_plain_cards
  end

  test "with several projects, one can be picked for each that has none, but not one that's taken" do
    link_hackatime
    make_project(hackatime_projects: [ "robot" ], synced_at: Time.current)
    other = make_project(name: "Cat site")
    with_hackatime("cat-site" => 600, "robot" => 7200) { get "/projects" }
    assert_select "form[action='/projects/#{other.id}'] [name='project[hackatime_projects][]']", 1
    assert_select "form[action='/projects/#{other.id}'] [value='cat-site']", 1
  end

  test "nobody is guided towards shipping after it closed" do
    stub(Clanker, :closed?, -> { true }) { get "/projects" }
    assert_select ".steps", 0
    assert_includes response.body, "Shipping closed on"
  end

  private

  def assert_step(number, title)
    assert_response :success
    assert_select ".steps li.current", 1
    assert_select ".steps li.current h3", /#{number}\s+#{title}/
  end

  def assert_plain_cards
    get "/projects"
    assert_response :success
    assert_select ".steps", 0
    assert_select ".project h3"
  end

  def make_project(**details) = @maker.projects.create!(name: "Robot", plan: "claude_pro", **details)
  def link_hackatime = @maker.update!(hackatime_token: "token", hackatime_uid: "42")

  # days: seconds per day, or an error to raise.
  def with_hackatime(error = nil, days: {}, **totals, &block)
    totals = error || totals
    stats = ->(_) { totals.is_a?(Hash) ? { totals: totals, trust_level: "blue" } : raise(totals, "offline") }
    per_day = ->(*, **) { days.is_a?(Hash) ? days : raise(days, "offline") }
    stub(Providers, :hackatime_stats, stats) { stub(Providers, :hackatime_ai_seconds, ->(*) { 0 }) { stub(Providers, :hackatime_days, per_day, &block) } }
  end

  # A stand-in for Loops that answers with this code, or can't be reached without one.
  def with_loops(code, sent, &block)
    answer = lambda do |request|
      sent << request
      raise Loops::Error, "Couldn't reach Loops" unless code
      Net::HTTPResponse::CODE_TO_OBJ[code.to_s].new("1.1", code.to_s, "")
    end
    stub(Loops, :setting, ->(name) { { api_key: "test-key", computer_link_id: "test-id" }.fetch(name) }) { stub(Loops, :perform, answer, &block) }
  end

  def stub(object, name, answer)
    real = object.method(name)
    object.define_singleton_method(name, &answer)
    yield
  ensure
    object.define_singleton_method(name, real)
  end
end
