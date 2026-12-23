require "test_helper"

class HomeTest < ActionDispatch::IntegrationTest
  test "says what it costs and when it ends" do
    get "/"
    assert_response :success
    assert_select "h1", /4 hours/
    assert_includes response.body, "Ends January 15"
    assert_no_match(/\b(3|three) hours/i, response.body)
  end
end
