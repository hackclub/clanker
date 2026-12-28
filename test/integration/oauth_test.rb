require "test_helper"

class OauthTest < ActionDispatch::IntegrationTest
  REAL_CURRENT_USER = ApplicationController.instance_method(:current_user)
  CLAUDE = "https://claude.ai/api/mcp/auth_callback".freeze
  VERIFIER = ("v" * 50).freeze
  CHALLENGE = Base64.urlsafe_encode64(Digest::SHA256.digest(VERIFIER), padding: false).freeze

  setup do
    @admin = User.create!(hca_id: "ada", first_name: "Ada", admin: true)
    @client_id = register([ CLAUDE ])["client_id"]
    as @admin
  end

  teardown { ApplicationController.define_method(:current_user, REAL_CURRENT_USER) }

  test "tells Claude where to go" do
    [ "/.well-known/oauth-protected-resource/mcp", "/.well-known/oauth-protected-resource" ].each do |path|
      get path
      assert_equal [ "http://www.example.com/mcp", [ "http://www.example.com" ] ], response.parsed_body.values_at("resource", "authorization_servers")
    end
    get "/.well-known/oauth-authorization-server"
    assert_equal [ "http://www.example.com", [ "S256" ] ], response.parsed_body.values_at("issuer", "code_challenge_methods_supported")
  end

  test "only Claude can register" do
    [ "https://evil.example/cb", "https://claude.ai.evil.example/api/mcp/auth_callback", "https://claude.ai/other", "http://claude.ai/api/mcp/auth_callback",
      "http://localhost@evil.example/cb", "http://localhost.evil.example/cb", "https://localhost/cb", "http://127.0.0.1:1/cb#x", "javascript:alert(1)", "", 5 ].each do |uri|
      register([ uri ])
      assert_response :bad_request, uri.inspect
      register([ CLAUDE, uri ])
      assert_response :bad_request, uri.inspect
    end
    [ nil, [] ].each { |uris| register(uris); assert_response :bad_request }
    register([ nil ])
    assert_response :bad_request
    register([ "http://localhost:3118/callback" ])
    assert_response :created
  end

  test "an admin allows it, and the tokens work and rotate" do
    get "/oauth/authorize", params: request_params
    assert_response :success
    assert_select "button[value=allow]"
    assert_includes response.headers["Content-Security-Policy"], "form-action 'self' https://claude.ai"
    assert_equal 0, McpGrant.count, "looking isn't allowing"
    code = allow
    tokens = trade(code)
    assert_equal "no-store", response.headers["Cache-Control"]
    assert works?(tokens["access_token"])
    [ code, *tokens.values_at("access_token", "refresh_token") ].each { |secret| assert_not_includes McpGrant.last.attributes.values.map(&:to_s), secret }

    fresh = refresh(tokens["refresh_token"])
    assert works?(fresh["access_token"])
    assert_not works?(tokens["access_token"])
    refresh(tokens["refresh_token"])
    assert_response :bad_request
    assert works?(fresh["access_token"]), "asking twice at once is fine"
    travel 2.minutes
    refresh(tokens["refresh_token"])
    assert_not works?(fresh["access_token"]), "an old refresh token later means it leaked"
  end

  test "a code works once, briefly, and only for who asked" do
    code = allow
    [ { code_verifier: "w" * 50 }, { code_verifier: nil }, { redirect_uri: "https://claude.com/api/mcp/auth_callback" }, { client_id: register([ CLAUDE, "http://localhost/x" ])["client_id"] },
      { resource: "https://other.example/mcp" }, { code: "x" }, { grant_type: "password" } ].each do |change|
      trade(code, **change)
      assert_response :bad_request, change.inspect
    end
    token = trade(code)["access_token"]
    assert works?(token)
    trade(code)
    assert_response :bad_request
    assert_not works?(token), "a code used twice leaked"

    code = allow
    travel(6.minutes) { trade(code); assert_response :bad_request }
  end

  test "refresh tokens end with the person's access" do
    token = trade(allow)["refresh_token"]
    refresh(token, client_id: "other")
    assert_response :bad_request
    travel(31.days) { refresh(token); assert_response :bad_request }
    @admin.update!(admin: false)
    refresh(token)
    assert_response :bad_request
    @admin.update!(admin: true, session_epoch: 1)
    refresh(token)
    assert_response :bad_request
  end

  test "never redirects to an address it doesn't know" do
    [ { redirect_uri: "https://evil.example" }, { redirect_uri: nil }, { client_id: "made-up" }, { client_id: nil }, { redirect_uri: "http://localhost:1/callback" } ].each do |change|
      get "/oauth/authorize", params: request_params(**change)
      assert_response :bad_request, change.inspect
      post "/oauth/authorize", params: request_params(**change, decision: "allow")
      assert_response :bad_request, change.inspect
    end
    [ { code_challenge: nil }, { code_challenge_method: "plain" }, { response_type: "token" }, { resource: "https://other.example" } ].each do |change|
      post "/oauth/authorize", params: request_params(**change, decision: "allow")
      assert_match(/\A#{Regexp.escape(CLAUDE)}\?error=/, response.location)
    end
    assert_equal 0, McpGrant.count
  end

  test "a computer's own port can change, but not its path" do
    id = register([ "http://localhost:3118/callback" ])["client_id"]
    get "/oauth/authorize", params: request_params(client_id: id, redirect_uri: "http://localhost:9999/callback")
    assert_response :success
    [ "http://localhost:3118/other", "http://127.0.0.1:3118/callback", CLAUDE ].each do |uri|
      get "/oauth/authorize", params: request_params(client_id: id, redirect_uri: uri)
      assert_response :bad_request, uri
    end
  end

  test "reviewers, makers and people who say no get nothing" do
    post "/oauth/authorize", params: request_params(decision: "deny")
    assert_includes response.location, "error=access_denied"
    as User.create!(hca_id: "rita", first_name: "Rita", reviewer: true)
    get "/oauth/authorize", params: request_params
    assert_response :forbidden
    assert_select "button[value=allow]", false
    post "/oauth/authorize", params: request_params(decision: "allow")
    assert_response :forbidden
    assert_equal 0, McpGrant.count
  end

  test "other sites can't press Allow" do
    ActionController::Base.allow_forgery_protection = true
    post "/oauth/authorize", params: request_params(decision: "allow")
    assert_response :unprocessable_entity
    assert_equal 0, McpGrant.count
  ensure
    ActionController::Base.allow_forgery_protection = false
  end

  test "logging in comes back here, and keeps nothing secret in the log" do
    ApplicationController.define_method(:current_user, REAL_CURRENT_USER)
    get "/oauth/authorize", params: request_params
    assert_redirected_to "/auth/hackclub"
    path = session[:return_to]["path"]
    assert path.start_with?("/oauth/authorize?")
    client = Object.new
    def client.authorize_url(state:, **) = "https://auth.hackclub.com/?state=#{state}"
    def client.exchange(**) = "token"
    real = [ Providers.method(:hack_club), Providers.method(:hack_club_identity) ]
    Providers.define_singleton_method(:hack_club) { client }
    Providers.define_singleton_method(:hack_club_identity) { |_| { "id" => "ada", "first_name" => "Ada" } }
    get "/auth/hackclub"
    get "/auth/callback", params: { code: "c", state: session[:oauth_state] }
    assert_redirected_to path
    assert_nil session[:return_to]

    log = StringIO.new
    logger = ActiveSupport::Logger.new(log)
    Rails.logger.broadcast_to(logger)
    code = allow
    tokens = trade(code)
    works?(tokens["access_token"])
    refresh(tokens["refresh_token"])
    assert_includes log.string, "/oauth/token"
    [ code, VERIFIER, *tokens.values_at("access_token", "refresh_token") ].each { |secret| assert_not_includes log.string, secret }
  ensure
    Rails.logger.stop_broadcasting_to(logger) if logger
    Providers.define_singleton_method(:hack_club, real[0]) if real
    Providers.define_singleton_method(:hack_club_identity, real[1]) if real
  end

  private

  def register(uris)
    post "/oauth/register", params: { client_name: "Claude", redirect_uris: uris }, as: :json
    response.parsed_body
  end

  def request_params(**change)
    { client_id: @client_id, redirect_uri: CLAUDE, response_type: "code", code_challenge: CHALLENGE, code_challenge_method: "S256", state: "s&1", resource: "http://www.example.com/mcp" }.merge(change).compact
  end

  def allow
    post "/oauth/authorize", params: request_params(decision: "allow")
    answer = Rack::Utils.parse_query(URI(response.location).query)
    assert_equal [ "s&1", "http://www.example.com" ], answer.values_at("state", "iss")
    answer.fetch("code")
  end

  def trade(code, **change)
    post "/oauth/token", params: { grant_type: "authorization_code", code: code, client_id: @client_id, redirect_uri: CLAUDE, code_verifier: VERIFIER }.merge(change).compact
    response.parsed_body
  end

  def refresh(token, client_id: @client_id)
    post "/oauth/token", params: { grant_type: "refresh_token", refresh_token: token, client_id: client_id }
    response.parsed_body
  end

  def works?(token)
    post "/mcp", params: { jsonrpc: "2.0", id: 1, method: "tools/list" }, headers: { "Authorization" => "Bearer #{token}", "Accept" => "application/json, text/event-stream" }, as: :json
    response.status == 200
  end

  def as(user)
    id = user.id
    ApplicationController.define_method(:current_user) { @current_user ||= User.find(id) }
  end
end
