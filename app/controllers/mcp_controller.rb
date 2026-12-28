# The MCP server Claude reviews projects through. ReviewTools has what it can do; this only lets it in.
# Claude acts as the admin who connected it (see OauthController).
class McpController < ActionController::API
  include ActionController::HttpAuthentication::Token::ControllerMethods
  include ActiveStorage::SetCurrent

  rate_limit to: 120, within: 1.minute, with: -> { render json: { error: "Too many requests." }, status: :too_many_requests }
  before_action :require_token!

  # Keeps nothing between requests, so restarts and more than one server are fine. The transport's own check of the
  # Host header is off because config.hosts already does that. Listening for changes is off because the tools never
  # change, and it would hold a thread for as long as Claude is connected.
  def handle
    server = ReviewTools.server(user: @user, review_url: ->(ship) { admin_submission_url(ship) })
    transport = MCP::Server::Transports::StreamableHTTPTransport.new(server, stateless: true, enable_json_response: true,
      dns_rebinding_protection: false, serve_subscriptions_listen: false)
    status, headers, body = transport.handle_request(request)
    response.headers.merge!(headers)
    render body: body.first, status: status, content_type: headers["Content-Type"] || headers["content-type"]
  end

  private

  # The header tells Claude where to log in.
  def require_token!
    @user = authenticate_with_http_token { |token, _| McpGrant.user_for(token) }
    return if @user
    response.headers["WWW-Authenticate"] = %(Bearer resource_metadata="#{oauth_resource_url}")
    render json: { error: "Log in first." }, status: :unauthorized
  end
end
