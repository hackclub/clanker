require "net/http"
require "json"

# A tiny OAuth 2 authorization-code client. Enough for Hack Club Auth and Hackatime.
class OauthClient
  class Error < StandardError; end
  class NotConfigured < Error; end

  def initialize(site:, client_id:, client_secret:, scope:)
    @site, @client_id, @client_secret, @scope = site, client_id, client_secret, scope
  end

  def authorize_url(redirect_uri:, state:, **extra)
    ensure_configured!
    query = { client_id: @client_id, redirect_uri: redirect_uri, response_type: "code", scope: @scope, state: state, **extra.compact }
    "#{@site}/oauth/authorize?#{query.to_query}"
  end

  # Returns the access token string.
  def exchange(code:, redirect_uri:)
    ensure_configured!
    uri = URI("#{@site}/oauth/token")
    request = Net::HTTP::Post.new(uri)
    request.set_form_data(client_id: @client_id, client_secret: @client_secret, code: code,
      redirect_uri: redirect_uri, grant_type: "authorization_code")
    response = send_request(uri, request)
    parse(response).fetch("access_token") { raise Error, "No access token in response" }
  end

  def get(path, token)
    uri = URI("#{@site}#{path}")
    request = Net::HTTP::Get.new(uri)
    request["Authorization"] = "Bearer #{token}"
    request["Accept"] = "application/json"
    parse(send_request(uri, request))
  end

  private

  # Always HTTPS, and never waits forever on a slow provider.
  def send_request(uri, request)
    Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 5, read_timeout: 10) { |http| http.request(request) }
  rescue Timeout::Error, SocketError, SystemCallError, OpenSSL::SSL::SSLError => error
    raise Error, "Couldn't reach #{@site}: #{error.class}"
  end

  def ensure_configured!
    raise NotConfigured, "OAuth client ID and secret are not set" if @client_id.blank? || @client_secret.blank?
  end

  def parse(response)
    raise Error, "HTTP #{response.code} from #{@site}" unless response.is_a?(Net::HTTPSuccess)
    JSON.parse(response.body)
  rescue JSON::ParserError
    raise Error, "Unreadable response from #{@site}"
  end
end
