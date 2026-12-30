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
end
