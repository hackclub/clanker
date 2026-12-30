require "test_helper"

class HomeTest < ActionDispatch::IntegrationTest
  REAL_CURRENT_USER = ApplicationController.instance_method(:current_user)
  IPHONE = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 Mobile/15E148"
  ANDROID = "Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 Chrome/140.0.0.0 Mobile Safari/537.36"

  teardown { ApplicationController.define_method(:current_user, REAL_CURRENT_USER) }

  test "says what it costs and when it ends" do
    get "/"
    assert_response :success
    assert_select "h1", /4 hours/
    assert_includes response.body, "Ends January 15"
    assert_no_match(/\b(3|three) hours/i, response.body)
  end

  test "one button goes straight to Hack Club Auth" do
    get "/"
    assert_select ".start-here a.btn[href='/auth/hackclub'][data-turbo=false]", { count: 1, text: "Click here to start!" }
    assert_select ".signup-bar a[href='/auth/hackclub'][data-turbo=false]"
    assert_select ".menubar a[href='/auth/hackclub'][data-turbo=false]", "Start"
    assert_select "#plans ~ .tablewrap a[href=?]", "/auth/hackclub?plan=claude_max"
    assert_select ".nudge", 0
    %w[how plans rules faq].each { |id| assert_select "##{id}", 1, id }

  end

  test "the start page, for a login that didn't work, says what signing up asks for" do
    get "/start?plan=supergrok"
    assert_select "h2", "SuperGrok, nice choice!"
    assert_includes response.body, "6 hours of building"
    assert_select ".signup li", /name and birthday/
    assert_select "a.btn[href=?][data-turbo=false]", "/auth/hackclub?plan=supergrok"
    get "/start"
    assert_select "h2", "SuperGrok, nice choice!"
  end

  test "a made-up plan is ignored" do
    get "/start?plan=free_money"
    assert_select "h2", "Hey! I'll be super brief."
    assert_select "a.btn[href='/auth/hackclub']"
  end

  test "the AI they picked is still picked after signing up" do
    sign_up(plan: "claude_pro")
    follow_redirect!
    assert_includes response.body, "You&#39;re in!"
    assert_select "h2", "Let's get you Claude Pro"
    assert_select "select[name='project[plan]'] option[selected][value=claude_pro]"
    post "/projects", params: { project: { name: "Robot", plan: "claude_pro" } }
    get "/projects/new"
    assert_select "select[name='project[plan]'] option[selected][value=chatgpt_plus]"
  end

  test "logging in without picking works like before, and only new people get the welcome" do
    2.times do |i|
      sign_up
      assert_redirected_to "/projects"
      follow_redirect!
      assert_select "h2", "Let's get you a month of AI"
      assert_equal i.zero?, response.body.include?("You&#39;re in!")
    end
  end

  test "inside Instagram and the like it opens the phone's real browser" do
    get "/start?plan=claude_pro", headers: { "User-Agent" => "#{IPHONE} Instagram 350.0.0" }
    assert_select "a.btn[href=?]", "x-safari-http://www.example.com/auth/hackclub?from=Instagram&plan=claude_pro", "Continue in Safari"
    assert_select ".signup a[href=?]", "/auth/hackclub?plan=claude_pro", 1, "there's still a way to stay"
    get "/", headers: { "User-Agent" => "#{IPHONE} Instagram 350.0.0" }
    assert_select ".start-here a.btn[href=?]", "x-safari-http://www.example.com/auth/hackclub?from=Instagram", "Click here to start!"
    assert_select ".start-here a[href='/auth/hackclub']", "Stay in Instagram"
    get "/start", headers: { "User-Agent" => "#{ANDROID} Instagram 350.0.0 Android" }
    assert_select "a.btn[href=?]", "intent://www.example.com/auth/hackclub?from=Instagram&plan=claude_pro#Intent;scheme=http;end"
    [ IPHONE, ANDROID, "Mozilla/5.0 (Macintosh) Instagram" ].each do |browser|
      get "/start", headers: { "User-Agent" => browser }
      assert_select "a.btn[href=?]", "/auth/hackclub?plan=claude_pro", 1, browser
    end
  end

  test "PostHog hears which app a login came from, and whether they left it" do
    instagram = "#{IPHONE} Instagram 350.0.0"
    assert_equal({ from_app: "Instagram", left_app: true }, login_event(IPHONE, from: "Instagram"))
    assert_equal({ from_app: "Instagram", left_app: false }, login_event(instagram))
    assert_equal({}, login_event(IPHONE, from: "MySpace"))
    assert_equal({}, login_event(IPHONE))
  end

  test "counts down, and stops asking once it's over" do
    { Time.utc(2027, 1, 10, 13) => "5 days left.", Time.utc(2027, 1, 14, 13) => "1 day left.", Time.utc(2027, 1, 16, 11) => "Last day!" }.each do |time, text|
      travel_to(time) { get "/" }
      assert_includes response.body, text
    end
    travel_to(Time.utc(2027, 1, 16, 13)) { get "/" }
    assert_includes response.body, "Clanker ended on January 15"
    assert_select ".home a[href*='/auth/hackclub']", 0
    assert_select ".signup-bar", 0
  end

  test "only brags about numbers worth bragging about" do
    get "/"
    assert_no_match(/have signed up/, response.body)
    User.insert_all((1..120).map { |i| { hca_id: "u#{i}" } })
    get "/"
    assert_includes response.body, "120 people"
    assert_no_match(/have shipped/, response.body)
  end

  test "someone logged in sees their next step instead of the sign-up button" do
    maker = log_in
    assert_nudge "Step 1 of 5: name your project"
    assert_includes response.body, "Ship by January 15"
    project = maker.projects.create!(name: "Robot", plan: "claude_pro")
    assert_nudge "Step 2 of 5: set up Hackatime"
    maker.update!(hackatime_token: "token", hackatime_uid: "42")
    assert_nudge "Step 3 of 5: start coding"
    project.update!(hackatime_projects: [ "robot" ], tracked_seconds: 5400, ai_seconds: 0)
    assert_nudge "Step 4 of 5: build for 4 hours", "You're 1.5 hours into Robot, with 2.5 to go."
    project.update!(tracked_seconds: 4 * 3600)
    assert_nudge "You did your 4 hours!"
  end

  test "after shipping, the project that needs them most comes first" do
    maker = log_in
    details = { plan: "claude_pro", description: "x", repo_url: "https://example.com/r", playable_url: "https://example.com/p", tracked_seconds: 4 * 3600, ai_seconds: 0 }
    robot = maker.projects.create!(name: "Robot", hackatime_projects: [ "robot" ], **details)
    robot.ship!
    assert_nudge "Robot is being reviewed"
    assert_no_match(/Ship by/, response.body)
    cat = maker.projects.create!(name: "Cat site", plan: "claude_pro", hackatime_projects: [ "cat" ], tracked_seconds: 3600, ai_seconds: 0)
    assert_nudge "Keep going on Cat site"
    cat.update!(tracked_seconds: 5 * 3600)
    assert_nudge "Cat site is ready to ship"
    robot.update!(shipped_at: nil, review_note: "Add a README.")
    assert_nudge "Robot needs a fix"
    robot.update!(shipped_at: Time.current, fulfilled_at: Time.current, review_note: nil)
    cat.destroy!
    assert_nudge "Your projects"
  end

  private

  # What a login says about the app it came from.
  def login_event(browser, **params)
    events, capture = [], PostHog.method(:capture)
    PostHog.define_singleton_method(:capture) { |**event| events << event }
    sign_up(browser: browser, **params)
    events.find { |event| event[:event] == "user_logged_in" }[:properties].slice(:from_app, :left_app)
  ensure
    PostHog.define_singleton_method(:capture, capture)
  end

  # Goes through the real login, with Hack Club Auth's side made up.
  def sign_up(browser: IPHONE, **params)
    real, identity = Providers.method(:hack_club), Providers.method(:hack_club_identity)
    client = Object.new
    client.define_singleton_method(:authorize_url) { |state:, **| "https://auth.hackclub.com/?state=#{state}" }
    client.define_singleton_method(:exchange) { |**| "token" }
    Providers.define_singleton_method(:hack_club) { client }
    Providers.define_singleton_method(:hack_club_identity) { |_| { "id" => "ident!new", "first_name" => "New", "last_name" => "Person" } }
    get "/auth/hackclub", params: params, headers: { "User-Agent" => browser }
    get "/auth/callback", params: { code: "x", state: response.location[/state=(\w+)/, 1] }, headers: { "User-Agent" => browser }
  ensure
    Providers.define_singleton_method(:hack_club, real)
    Providers.define_singleton_method(:hack_club_identity, identity)
  end

  def log_in
    maker = User.create!(hca_id: "maker", first_name: "Maker", last_name: "Test")
    ApplicationController.define_method(:current_user) { @current_user ||= User.find(maker.id) }
    maker
  end

  def assert_nudge(title, text = nil)
    get "/"
    assert_response :success
    assert_select ".nudge h2", title
    assert_select ".nudge p", text if text
    assert_select ".nudge a.btn[href='/projects']", 1
    assert_select ".home a[href*='/auth/hackclub']", 0
  end
end
