require "test_helper"

class AnalyticsTest < ActionDispatch::IntegrationTest
  test "only production sends anything to PostHog, even when there's a key" do
    real = ENV["POSTHOG_PROJECT_TOKEN"]
    ENV["POSTHOG_PROJECT_TOKEN"] = "phc_test"
    get "/"
    assert_select "body[data-controller=analytics]"
    assert_select "body[data-analytics-token-value]", 0
    assert_nil Clanker.posthog_token

    environment = Rails.env
    begin
      Rails.env = "production"
      assert_equal "phc_test", Clanker.posthog_token
    ensure
      Rails.env = environment
    end
  ensure
    ENV["POSTHOG_PROJECT_TOKEN"] = real
  end

  INSTAGRAM = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 Mobile/15E148 Instagram 350.0.0"

  test "starting a login goes by PostHog's cookie, so it's tied to the recording" do
    visitor = "01a2c811-4024-75e7-856b-eda6640ec381"
    cookie = { distinct_id: visitor, "$sesid": [ 1, "recording", 1 ], "$user_state": "anonymous" }.to_json
    event = events { start_login("User-Agent" => INSTAGRAM, "Cookie" => "ph__posthog=#{ERB::Util.url_encode(cookie)}") }.sole
    assert_equal [ "login_started", visitor ], event.values_at(:event, :distinct_id)
    assert_equal({ device: "phone", app: "Instagram", email_filled_in: false, from_app: "Instagram", "$session_id" => "recording",
      "$process_person_profile" => false }, event[:properties])
  end

  test "a missing or broken PostHog cookie never stops a login" do
    [ "", "nonsense", "[1]", "null", '{"$sesid":"x"}', '{"distinct_id":{}}', "%FF" ].each do |cookie|
      reset!
      event = events { start_login("Cookie" => "ph__posthog=#{cookie == "%FF" ? cookie : ERB::Util.url_encode(cookie)}") }.sole
      assert_match(/\A\h{8}-/, event[:distinct_id], cookie)
      assert_match "auth.hackclub.com", response.location
    end
  end

  test "says why a login failed" do
    assert_failed("cancelled") { start_login; get "/auth/callback", params: { error: "access_denied" } }
    assert_failed("lost_session") { reset!; get "/auth/callback", params: { code: "x", state: "y" } }
    assert_failed("wrong_state") { start_login; get "/auth/callback", params: { code: "x", state: "y" } }
    assert_failed("hack_club_error", detail: "HTTP 500") { get "/auth/callback", params: { code: "x", state: start_login } }
  end

  private

  def assert_failed(reason, **more, &block)
    event = events(&block).last
    assert_redirected_to "/start"
    assert_equal "login_failed", event[:event]
    assert_equal({ device: "computer", reason: reason, "$process_person_profile" => false, **more }, event[:properties])
  end

  # Presses the login button, with a Hack Club Auth that breaks on the way back. Returns the state it was given.
  def start_login(headers = {})
    real, client = Providers.method(:hack_club), Object.new
    client.define_singleton_method(:authorize_url) { |state:, **| "https://auth.hackclub.com/?state=#{state}" }
    client.define_singleton_method(:exchange) { |**| raise OauthClient::Error, "HTTP 500" }
    Providers.define_singleton_method(:hack_club) { client }
    @real_hack_club ||= real
    get "/auth/hackclub", headers: headers
    response.location[/state=(\w+)/, 1]
  end

  teardown { Providers.define_singleton_method(:hack_club, @real_hack_club) if @real_hack_club }

  # Everything sent to PostHog while the block runs.
  def events
    sent, capture = [], PostHog.method(:capture)
    PostHog.define_singleton_method(:capture) { |**event| sent << event }
    yield
    sent
  ensure
    PostHog.define_singleton_method(:capture, capture)
  end
end
