require "test_helper"

class ClaudeReviewTest < ActionDispatch::IntegrationTest
  KEY = "k" * 40
  REAL_ENTRIES = Ships.method(:entries)
  REAL_CURRENT_USER = ApplicationController.instance_method(:current_user)
  APPROVED = { outcome: "approved", technical_features: "Line following with PID, Bluetooth remote", analysis: "Drove the robot in the demo",
    reasoning: "Real hardware, 30 commits", originality: "No similar repo found" }.freeze

  setup do
    ENV["REVIEW_API_KEY"] = KEY
    Ships.define_singleton_method(:entries) { [] }
    @maker = person("maker", slack_id: "UMAKER", email: "maker@example.com", address_line1: "15 Falls Road", birthday: "2010-05-05")
    @reviewer = person("rita", reviewer: true)
    @admin = person("ada", admin: true)
    @project = @maker.projects.create!(name: "Robot", description: "A robot", repo_url: "https://example.com/robot", playable_url: "https://example.com/play",
      plan: "claude_pro", hackatime_projects: [ "robot" ], tracked_seconds: 4 * 3600, ai_seconds: 0).tap(&:ship!)
    @ship = @project.submissions.first
  end

  teardown do
    ENV.delete("REVIEW_API_KEY")
    Ships.define_singleton_method(:entries, REAL_ENTRIES)
    ApplicationController.define_method(:current_user, REAL_CURRENT_USER)
  end

  test "needs the key, and is off without a good one" do
    paths = [ "/api/submissions", "/api/submissions/#{@ship.id}" ]
    [ nil, "", "wrong", KEY + "x" ].each do |key|
      paths.each { |path| get path, headers: headers(key); assert_response :unauthorized }
      send_review(APPROVED, key: key)
      assert_response :unauthorized
    end
    as @admin
    get paths.first
    assert_response :unauthorized, "being logged in isn't enough"
    [ nil, "", "short" ].each do |key|
      ENV["REVIEW_API_KEY"] = key
      get paths.first, headers: headers(key)
      assert_response :not_found
    end
    assert_nil @ship.reload.claude_reviewed_at
  end

  test "reads the queue without personal details" do
    get "/api/submissions", headers: headers
    assert_equal [ @ship.id ], response.parsed_body["submissions"].pluck("id")
    get "/api/submissions/#{@ship.id}", headers: headers
    assert_response :success
    assert_equal [ "Robot", 4.0, "https://example.com/robot" ], response.parsed_body["submission"].values_at("name", "tracked_hours", "repo_url")
    [ "maker@example.com", "Falls Road", "2010-05-05", "UMAKER", "Maker" ].each { |secret| assert_not_includes response.body, secret }
    assert response.parsed_body["submission"]["duplicates_checked"]
    Ships.define_singleton_method(:entries) { raise Ships::Error, "down" }
    get "/api/submissions/#{@ship.id}", headers: headers
    assert_equal false, response.parsed_body["submission"]["duplicates_checked"]
    get "/api/submissions/0", headers: headers
    assert_response :not_found
  end

  test "an approval is only a draft, and a person's approval uses it" do
    send_review(APPROVED)
    assert_response :success
    assert @ship.reload.pending?
    assert_not @project.reload.approved?
    get "/api/submissions", headers: headers
    assert_empty response.parsed_body["submissions"]

    as @reviewer
    get "/admin"
    assert_includes response.body, "Claude would approve"
    get "/admin/submissions/#{@ship.id}"
    [ "Real hardware, 30 commits", "No similar repo found" ].each { |text| assert_includes response.body, text }
    assert_equal APPROVED[:analysis], css_select("textarea[name=analysis]").text.strip
    post "/admin/submissions/#{@ship.id}/approve", params: { approved_hours: "4", analysis: APPROVED[:analysis], technical_features: APPROVED[:technical_features] }
    assert @ship.reload.approved?
    assert_not_includes @ship.full_justification, "Real hardware"
    send_review(APPROVED)
    assert_response :unprocessable_entity
  end

  test "a rejection drafts the message, and the maker sees nothing yet" do
    send_review(outcome: "rejected", feedback: "Add a README", reasoning: "One prompt")
    assert_equal "Add a README", @ship.reload.feedback
    as @maker
    get "/projects"
    [ "Add a README", "One prompt", "Claude would" ].each { |text| assert_not_includes response.body, text }
    @maker.update!(reviewer: true)
    get "/admin"
    assert_not_includes response.body, "Claude would"
    get "/admin/submissions/#{@ship.id}"
    assert_response :not_found
  end

  test "manual review goes to second review" do
    send_review(outcome: "manual_review", flag: "Repo is 404 for me")
    assert @ship.reload.escalated?
    as @admin
    get "/admin/submissions/#{@ship.id}"
    assert_select ".flash", /from Claude.*Repo is 404 for me/m
    assert_raises(Submission::Refused) { @ship.send_back!(by: @reviewer, feedback: "no") }
  end

  test "never writes over a reviewer, but can replace its own draft" do
    @ship.save_draft!(by: @reviewer, hours: "", feedback: "", analysis: "My own words")
    send_review(APPROVED)
    assert_equal [ "My own words", APPROVED[:technical_features] ], [ @ship.reload.analysis, @ship.technical_features ]
    send_review(outcome: "rejected", feedback: "Broken demo", reasoning: "It crashes")
    assert_equal [ "My own words", nil, "Broken demo" ], [ @ship.reload.analysis, @ship.technical_features, @ship.feedback ]
    @ship.claim!(@reviewer)
    send_review(APPROVED)
    assert_response :unprocessable_entity
  end

  test "refuses incomplete, unknown and oversized reviews" do
    [ {}, { outcome: "paid" }, APPROVED.except(:originality), APPROVED.merge(reasoning: " "), { outcome: "rejected", reasoning: "x" }, { outcome: "manual_review" },
      APPROVED.merge(analysis: "x" * 5001), APPROVED.merge(outcome: [ "approved" ]), APPROVED.merge(analysis: { a: 1 }) ].each do |review|
      send_review(review)
      assert_response :unprocessable_entity, review.inspect.first(80)
    end
    send_review(APPROVED.merge(status: "approved", approved_hours: 99, paid_at: "2026-12-28"))
    assert_equal [ "pending", nil, nil ], [ @ship.reload.status, @ship.approved_hours, @ship.paid_at ]
  end

  test "what Claude writes can't run as HTML" do
    send_review(APPROVED.merge(reasoning: "<script>alert(1)</script>"))
    as @reviewer
    get "/admin/submissions/#{@ship.id}"
    assert_not_includes response.body, "<script>alert(1)"
  end

  private

  def person(name, **attributes) = User.create!(hca_id: name, first_name: name.capitalize, last_name: "Test", **attributes)
  def headers(key = KEY) = { "Authorization" => ("Bearer #{key}" if key) }.compact
  def send_review(review = {}, key: KEY, **texts) = post("/api/submissions/#{@ship.id}/review", params: review.merge(texts), headers: headers(key), as: :json)

  def as(user)
    id = user.id
    ApplicationController.define_method(:current_user) { @current_user ||= User.find(id) }
  end
end
