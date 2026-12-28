# An app that asked to connect to the MCP server. Its id is what it told us, signed, so there's nothing to store.
# Only Claude can connect: codes are never sent to any other address.
McpClient = Data.define(:id, :name, :redirect_uris) do
  const_set :CALLBACKS, %w[https://claude.ai/api/mcp/auth_callback https://claude.com/api/mcp/auth_callback].freeze

  def self.register(name:, redirect_uris:)
    uris = Array(redirect_uris).first(10)
    return unless uris.any? && uris.all? { |uri| allowed?(uri) }
    name = name.is_a?(String) ? name.squish.first(60).presence : nil
    new(id: verifier.generate([ name || "Claude", uris ]), name: name || "Claude", redirect_uris: uris)
  end

  def self.find(id)
    name, uris = verifier.verified(id.to_s)
    new(id: id, name: name, redirect_uris: uris) if name
  end

  def self.verifier = Rails.application.message_verifier(:mcp_client)

  # Claude Code listens on your own computer, on a port that can change each time.
  def self.loopback(uri)
    parsed = URI.parse(uri)
    parsed if parsed.is_a?(URI::HTTP) && parsed.scheme == "http" && %w[localhost 127.0.0.1].include?(parsed.host) && !parsed.userinfo && !parsed.fragment && !parsed.query
  rescue URI::InvalidURIError
    nil
  end

  def self.allowed?(uri) = uri.is_a?(String) && uri.length <= 200 && (self::CALLBACKS.include?(uri) || loopback(uri).present?)

  def redirects_to?(uri)
    return false unless self.class.allowed?(uri)
    here = self.class.loopback(uri)
    redirect_uris.include?(uri) || (here && redirect_uris.any? { |known| (local = self.class.loopback(known)) && [ local.host, local.path ] == [ here.host, here.path ] })
  end
end
