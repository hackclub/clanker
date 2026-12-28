# The MCP server Claude reviews projects through. ReviewTools has what it can do; this only lets it in.
#
# Every request needs "Authorization: Bearer <key>", with the key from review_api.key in credentials or
# REVIEW_API_KEY in the environment. Without a key of at least 32 characters the server is a 404.
class McpController < ActionController::API
  include ActionController::HttpAuthentication::Token::ControllerMethods
  include ActiveStorage::SetCurrent

  KEY_MIN = 32

  rate_limit to: 120, within: 1.minute, with: -> { problem("Too many requests.", :too_many_requests) }
  before_action :require_key!

  # Keeps nothing between requests, so restarts and more than one server are fine. The transport's own check of the
  # Host header is off because config.hosts already does that. Listening for changes is off because the tools never
  # change, and it would hold a thread for as long as Claude is connected.
  def handle
    server = ReviewTools.server(review_url: ->(ship) { admin_submission_url(ship) })
    transport = MCP::Server::Transports::StreamableHTTPTransport.new(server, stateless: true, enable_json_response: true,
      dns_rebinding_protection: false, serve_subscriptions_listen: false)
    status, headers, body = transport.handle_request(request)
    response.headers.merge!(headers)
    render body: body.first, status: status, content_type: headers["Content-Type"] || headers["content-type"]
  end

  private

  def require_key!
    key = Rails.application.credentials.dig(:review_api, :key).presence || ENV["REVIEW_API_KEY"].to_s
    return problem("Not found.", :not_found) if key.length < KEY_MIN
    known = authenticate_with_http_token { |given, _| ActiveSupport::SecurityUtils.secure_compare(given, key) }
    problem("Wrong key.", :unauthorized) unless known
  end

  def problem(message, status) = render(json: { error: message }, status: status)
end
