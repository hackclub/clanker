# Lets an admin connect Claude to the MCP server by logging in with Hack Club: OAuth 2.1 with PKCE, the way MCP wants it.
# Claude finds the addresses, registers itself, sends the person to #authorize, and trades the code it gets back for tokens.
class OauthController < ApplicationController
  skip_forgery_protection only: [ :register, :token ] # Claude's servers call these, without cookies
  rate_limit to: 60, within: 1.minute, with: -> { render json: { error: "slow_down" }, status: :too_many_requests }
  before_action :check_request, only: [ :authorize, :decide ]

  # Browsers also check where a form's answer redirects to.
  content_security_policy(only: [ :authorize, :decide ]) do |policy|
    policy.form_action :self, "https://claude.ai", "https://claude.com", "http://localhost:*", "http://127.0.0.1:*"
  end

  def resource
    render json: { resource: mcp_url, authorization_servers: [ request.base_url ], bearer_methods_supported: [ "header" ], resource_name: "Clanker reviews" }
  end

  def server
    render json: {
      issuer: request.base_url, authorization_endpoint: oauth_authorize_url, token_endpoint: oauth_token_url, registration_endpoint: oauth_register_url,
      response_types_supported: [ "code" ], grant_types_supported: [ "authorization_code", "refresh_token" ],
      code_challenge_methods_supported: [ "S256" ], token_endpoint_auth_methods_supported: [ "none" ], authorization_response_iss_parameter_supported: true
    }
  end

  def register
    client = McpClient.register(name: params[:client_name], redirect_uris: params[:redirect_uris])
    return render(json: { error: "invalid_redirect_uri", error_description: "Only Claude can connect to this." }, status: :bad_request) unless client
    render status: :created, json: { client_id: client.id, client_name: client.name, redirect_uris: client.redirect_uris,
      grant_types: [ "authorization_code", "refresh_token" ], response_types: [ "code" ], token_endpoint_auth_method: "none" }
  end

  # Asks the person. Logs them in first if needed.
  def authorize
    unless current_user
      return refuse("That link is too long.") if request.fullpath.length > 2000
      session[:return_to] = { "path" => request.fullpath, "until" => 10.minutes.from_now.to_i }
      return redirect_to(login_path)
    end
    refuse("Only Clanker admins can connect Claude.", :forbidden) unless current_user.admin?
  end

  def decide
    return refuse("Only Clanker admins can connect Claude.", :forbidden) unless current_user&.admin?
    return back_to_claude(error: "access_denied") unless params[:decision] == "allow"
    code = McpGrant.start!(user: current_user, client_id: @client.id, redirect_uri: @redirect_uri, code_challenge: @request[:code_challenge])
    back_to_claude(code: code)
  end

  def token
    response.headers["Cache-Control"] = "no-store"
    given = params.permit(:grant_type, :code, :client_id, :redirect_uri, :code_verifier, :refresh_token, :resource)
    return render(json: { error: "invalid_target" }, status: :bad_request) unless for_us?(given[:resource])
    tokens =
      case given[:grant_type]
      when "authorization_code" then McpGrant.trade_code(**given.to_h.symbolize_keys.slice(:code, :client_id, :redirect_uri, :code_verifier).reverse_merge(code: nil, client_id: nil, redirect_uri: nil, code_verifier: nil))
      when "refresh_token" then McpGrant.refresh(token: given[:refresh_token], client_id: given[:client_id])
      else return render(json: { error: "unsupported_grant_type" }, status: :bad_request)
      end
    tokens ? render(json: tokens) : render(json: { error: "invalid_grant" }, status: :bad_request)
  end

  private

  # Until we know the app and its address are real, nobody is sent anywhere.
  def check_request
    @request = params.permit(:client_id, :redirect_uri, :response_type, :code_challenge, :code_challenge_method, :state, :resource, :scope)
    @client, @redirect_uri = McpClient.find(@request[:client_id]), @request[:redirect_uri]
    return refuse("This link isn't from an app we know. Try connecting again from Claude.") unless @client&.redirects_to?(@redirect_uri)
    return back_to_claude(error: "unsupported_response_type") unless @request[:response_type] == "code"
    return back_to_claude(error: "invalid_request") unless @request[:code_challenge_method] == "S256" && @request[:code_challenge].to_s.match?(/\A[\w-]{43}\z/)
    back_to_claude(error: "invalid_target") unless for_us?(@request[:resource])
  end

  def for_us?(resource) = resource.blank? || resource.to_s.chomp("/") == mcp_url

  def back_to_claude(**answer)
    query = { **answer, state: @request[:state], iss: request.base_url }.compact.to_query
    redirect_to "#{@redirect_uri}?#{query}", allow_other_host: true, status: :see_other
  end

  def refuse(message, status = :bad_request)
    @refusal = message
    render :authorize, status: status
  end
end
