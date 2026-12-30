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

  test "signing up goes email, prize, rules, Hack Club Auth" do
    get "/"
    assert_select ".start-here form[action='/start'][data-turbo=false] input[type=email][required]", 1
    assert_select ".signup-bar a[href='/start']"
    assert_select ".nudge", 0
    %w[how plans rules faq].each { |id| assert_select "##{id}", 1, id }

    post "/start", params: { email: " New@Example.com " }
    assert_redirected_to "/start/prize"
    follow_redirect!
    assert_equal Plan.keys.sort, css_select(".prizes a").map { |link| link["href"][/plan=(\w+)/, 1] }.sort
    get "/start/rules?plan=supergrok"
    assert_select "h2", "Here's how you get SuperGrok"
    assert_includes response.body, "Build something for 6 hours."
    assert_select ".signup b.ph-no-capture", "new@example.com"
    assert_select ".signup a.btn[href='/auth/hackclub'][data-turbo=false]"
    assert_equal "new@example.com", login_hint("/auth/hackclub")
  end

  test "picking a plan in the table skips that step, and picking later works too" do
    get "/"
    assert_select "#plans ~ .tablewrap a[href=?]", "/start?plan=claude_max"
    get "/start?plan=claude_max"
    assert_select "h2", "Claude Max, nice choice!"
    post "/start", params: { email: "new@example.com" }
    assert_redirected_to "/start/rules"
    reset!
    get "/start?plan=free_money"
    assert_select "h2", "Let's get you a month of AI"
    post "/start", params: { email: "new@example.com" }
    get "/start/rules"
    assert_select "h2", "Here's how you get it"
    assert_includes response.body, "Build something for 4 hours."
  end

  test "an email that isn't one is asked for again, and no step works without it" do
    [ "", "me", "a@b c", "#{"a" * 250}@example.com" ].each do |email|
      post "/start", params: { email: email }
      assert_response :unprocessable_entity
      assert_select "[role=alert]", /doesn't look right/
    end
    %w[prize rules].each do |step|
      get "/start/#{step}"
      assert_redirected_to "/start"
    end
  end

  test "an email we know goes straight to logging in" do
    User.create!(hca_id: "old", email: "Old@example.com")
    post "/start", params: { email: "old@example.com" }
    assert_redirected_to "/auth/hackclub"
    assert_equal "old@example.com", login_hint("/auth/hackclub")
    post "/start", params: { email: "old@example.com" }, headers: { "User-Agent" => "#{IPHONE} Instagram 350.0.0" }
    assert_select "a.btn[href^='x-safari-']", "Log in with Safari"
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

  test "inside Instagram and the like it opens the phone's real browser, and takes the email along" do
    { "#{IPHONE} Instagram 350.0.0" => %r{\Ax-safari-(http://www\.example\.com/auth/hackclub\?.+)\z},
      "#{ANDROID} Instagram 350.0.0 Android" => %r{\Aintent://(www\.example\.com/auth/hackclub\?.+)#Intent;scheme=http;end\z} }.each do |browser, address|
      reset!
      post "/start", params: { email: "new@example.com" }, headers: { "User-Agent" => browser }
      get "/start/rules?plan=claude_pro", headers: { "User-Agent" => browser }
      assert_select ".signup a[href='/auth/hackclub']", "Stay in Instagram"
      link = css_select(".signup a.btn").first
      assert_match(/\AContinue in (Safari|your browser)\z/, link.text)
      url = link["href"][address, 1]
      assert_not_includes CGI.unescape(url), "new@example.com"
      assert_includes url, "from=Instagram&plan=claude_pro"
      reset! # the other browser doesn't have their session
      assert_equal "new@example.com", login_hint("/auth/hackclub?#{url.split("?").last}")
    end
    [ IPHONE, ANDROID, "Mozilla/5.0 (Macintosh) Instagram" ].each do |browser|
      reset!
      post "/start", params: { email: "new@example.com" }
      get "/start/rules", headers: { "User-Agent" => browser }
      assert_select ".signup a.btn[href='/auth/hackclub']", 1, browser
    end
  end

  test "a made-up or old email link just doesn't fill anything in" do
    token = EmailToken.write("new@example.com")
    assert_equal "new@example.com", EmailToken.read(token)
    [ nil, "", "nonsense", token.reverse ].each { |bad| assert_nil EmailToken.read(bad) }
    travel_to(2.hours.from_now) { assert_nil EmailToken.read(token) }
    assert_nil login_hint("/auth/hackclub?email_token=nonsense")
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
    assert_select ".home a[href^='/start'], .home form.email", 0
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

  # The email Hack Club Auth is given.
  def login_hint(path)
    real = Providers.method(:hack_club)
    Providers.define_singleton_method(:hack_club) { OauthClient.new(site: "https://auth.hackclub.com", client_id: "id", client_secret: "secret", scope: "email") }
    get path
    assert_response :redirect
    Rack::Utils.parse_query(URI(response.location).query)["login_hint"]
  ensure
    Providers.define_singleton_method(:hack_club, real)
  end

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
    assert_select ".home a[href^='/start'], .home form.email", 0
  end
end
