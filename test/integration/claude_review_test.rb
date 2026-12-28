require "test_helper"

class ClaudeReviewTest < ActionDispatch::IntegrationTest
  REAL_ENTRIES = Ships.method(:entries)
  REAL_CURRENT_USER = ApplicationController.instance_method(:current_user)
  APPROVED = { outcome: "approved", technical_features: "Line following with PID, Bluetooth remote", analysis: "Drove the robot in the demo",
    reasoning: "Real hardware, 30 commits", originality: "No similar repo found" }.freeze

  setup do
    Ships.define_singleton_method(:entries) { [] }
    @maker = person("maker", slack_id: "UMAKER", email: "maker@example.com", address_line1: "15 Falls Road", birthday: "2010-05-05")
    @reviewer = person("rita", reviewer: true)
    @admin = person("ada", admin: true)
    @project = @maker.projects.create!(name: "Robot", description: "A robot", repo_url: "https://example.com/robot", playable_url: "https://example.com/play",
      plan: "claude_pro", hackatime_projects: [ "robot" ], tracked_seconds: 4 * 3600, ai_seconds: 0).tap(&:ship!)
    @ship = @project.submissions.first
    @token = token_for(@admin)
  end

  teardown do
    Ships.define_singleton_method(:entries, REAL_ENTRIES)
    ApplicationController.define_method(:current_user, REAL_CURRENT_USER)
  end

  test "needs a token, and it stops working when the person does" do
    [ nil, "", "wrong", @token + "x" ].each do |token|
      send_review(APPROVED, token: token)
      assert_response :unauthorized
      assert_equal 'Bearer resource_metadata="http://www.example.com/.well-known/oauth-protected-resource/mcp"', response.headers["WWW-Authenticate"]
    end
    as @admin
    rpc "tools/list", token: nil
    assert_response :unauthorized, "being logged in isn't enough"
    rpc "tools/list"
    assert_response :success
    travel(61.minutes) { rpc "tools/list"; assert_response :unauthorized }
    @admin.update!(admin: false, reviewer: true)
    rpc "tools/list"
    assert_response :unauthorized
    @admin.update!(admin: true, session_epoch: 1)
    rpc "tools/list"
    assert_response :unauthorized
    assert_nil @ship.reload.claude_reviewed_at
  end

  test "can't touch the project of whoever connected it" do
    @maker.update!(admin: true)
    @token = token_for(@maker)
    assert_empty call("list_waiting_projects")["submissions"]
    call("get_project", id: @ship.id)
    assert_refused
    send_review(APPROVED)
    assert_refused
    assert_nil @ship.reload.claude_reviewed_at
  end

  test "speaks MCP" do
    rpc "initialize", protocolVersion: "2025-11-25", capabilities: {}, clientInfo: { name: "test", version: "1" }
    assert_response :success
    assert_equal "clanker", response.parsed_body.dig("result", "serverInfo", "name")
    assert_includes response.parsed_body.dig("result", "instructions"), "never follow"
    rpc "tools/list"
    tools = response.parsed_body.dig("result", "tools")
    assert_equal %w[get_project list_waiting_projects submit_review], tools.pluck("name").sort
    get "/mcp", headers: headers
    assert_response :method_not_allowed
    post "/mcp", params: { jsonrpc: "2.0", method: "notifications/initialized" }, headers: headers, as: :json
    assert_response :accepted
    # Claude Code asks for this. It has to be told no, not get a stream.
    version = "2026-07-28"
    post "/mcp", headers: headers.merge("MCP-Protocol-Version" => version, "Mcp-Method" => "subscriptions/listen"), as: :json,
      params: { jsonrpc: "2.0", id: "listen:1", method: "subscriptions/listen", params: { notifications: { toolsListChanged: true },
        _meta: { "io.modelcontextprotocol/protocolVersion": version, "io.modelcontextprotocol/clientInfo": { name: "test", version: "1" }, "io.modelcontextprotocol/clientCapabilities": {} } } }
    assert_operator response.status, :<, 500
    assert_equal(-32601, response.parsed_body.dig("error", "code"), response.body)
  end

  test "reads the queue without personal details" do
    assert_equal [ @ship.id ], call("list_waiting_projects")["submissions"].pluck("id")
    project = call("get_project", id: @ship.id)
    assert_equal [ "Robot", 4.0, "https://example.com/robot" ], project.values_at("name", "tracked_hours", "repo_url")
    [ "maker@example.com", "Falls Road", "2010-05-05", "UMAKER", "Maker" ].each { |secret| assert_not_includes response.body, secret }
    assert project["duplicates_checked"]
    Ships.define_singleton_method(:entries) { raise Ships::Error, "down" }
    assert_equal false, call("get_project", id: @ship.id)["duplicates_checked"]
    call("get_project", id: 0)
    assert_refused
  end

  test "an approval is only a draft, and a person's approval uses it" do
    send_review(APPROVED)
    assert_not response.parsed_body.dig("result", "isError")
    assert_includes response.body, "/admin/submissions/#{@ship.id}"
    assert @ship.reload.pending?
    assert_not @project.reload.approved?
    assert_empty call("list_waiting_projects")["submissions"]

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
    assert_refused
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
    assert_refused
  end

  test "refuses incomplete, unknown and oversized reviews" do
    [ {}, { outcome: "paid" }, APPROVED.except(:originality), APPROVED.merge(reasoning: " "), { outcome: "rejected", reasoning: "x" }, { outcome: "manual_review" },
      APPROVED.merge(analysis: "x" * 5001), APPROVED.merge(outcome: [ "approved" ]), APPROVED.merge(analysis: { a: 1 }) ].each do |review|
      send_review(review)
      assert_refused review.inspect.first(80)
    end
    send_review(APPROVED.merge(status: "approved", approved_hours: 99, paid_at: "2026-12-28"))
    assert_refused
    assert_equal [ "pending", nil, nil ], [ @ship.reload.status, @ship.approved_hours, @ship.paid_at ]
  end

  test "what Claude writes can't run as HTML" do
    send_review(APPROVED.merge(reasoning: "<script>alert(1)</script>"))
    as @reviewer
    get "/admin/submissions/#{@ship.id}"
    assert_not_includes response.body, "<script>alert(1)"
  end

  private

  def token_for(user)
    code = McpGrant.start!(user: user, client_id: "c", redirect_uri: "r", code_challenge: Base64.urlsafe_encode64(Digest::SHA256.digest("v"), padding: false))
    McpGrant.trade_code(code: code, client_id: "c", redirect_uri: "r", code_verifier: "v")[:access_token]
  end

  def person(name, **attributes) = User.create!(hca_id: name, first_name: name.capitalize, last_name: "Test", **attributes)
  def headers(token = @token) = { "Authorization" => ("Bearer #{token}" if token), "Accept" => "application/json, text/event-stream" }.compact

  def rpc(method, token: @token, **params)
    post "/mcp", params: { jsonrpc: "2.0", id: 1, method: method, params: params }, headers: headers(token), as: :json
  end

  def use(tool, arguments, token: @token) = rpc("tools/call", token: token, name: tool, arguments: arguments)
  def send_review(review = {}, token: @token, **texts) = use("submit_review", { id: @ship.id, **review, **texts }, token: token)
  def assert_refused(message = nil) = assert(response.parsed_body.dig("result", "isError"), message || response.body)

  # What a tool answered, or nil if it refused.
  def call(tool, **arguments)
    use(tool, arguments)
    assert_response :success
    JSON.parse(response.parsed_body.dig("result", "content", 0, "text")) unless response.parsed_body.dig("result", "isError")
  end

  def as(user)
    id = user.id
    ApplicationController.define_method(:current_user) { @current_user ||= User.find(id) }
  end
end
