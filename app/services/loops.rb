require "net/http"
require "json"

# Sends one email to one person with Loops (https://loops.so/docs/transactional), as a transactional email: the
# wording lives there, and nobody ends up on a mailing list. Only for emails somebody asked for or needs.
#
# Needs loops.api_key in credentials, or LOOPS_API_KEY in the environment, and the ID of each email in EMAILS, as
# loops.computer_link_id or LOOPS_COMPUTER_LINK_ID. An email without both is off, so check on? first.
module Loops
  class Error < StandardError; end

  ENDPOINT = URI("https://app.loops.so/api/v1/transactional")
  # Each email and the variables it has. Loops refuses to send one that's missing any.
  EMAILS = { computer_link: %i[projectName planName], review_result: %i[subject opening feedback nextStep] }.freeze

  def self.on?(email) = api_key.present? && id_of(email).present?

  # Returning means Loops took it, not that it has arrived.
  # key: something unique to this email, so Loops refuses to send it twice within a day.
  def self.deliver(email, to:, key: nil, **variables)
    raise Error, "The #{email} email isn't set up." unless on?(email)
    raise ArgumentError, "#{email} needs #{EMAILS.fetch(email).join(', ')}" unless variables.keys.sort == EMAILS.fetch(email).sort

    request = Net::HTTP::Post.new(ENDPOINT, "Authorization" => "Bearer #{api_key}", "Content-Type" => "application/json")
    request.body = { transactionalId: id_of(email), email: to, addToAudience: false, dataVariables: variables }.to_json
    request["Idempotency-Key"] = key if key
    response = perform(request)
    raise Error, "Loops already got this email, so look there before sending it again." if key && response.code == "409"
    # Not Loops' own message: it can have the person's address in it, and errors get logged.
    raise Error, "Loops didn't take the #{email} email (HTTP #{response.code})." unless response.is_a?(Net::HTTPSuccess)
  end

  def self.perform(request)
    Net::HTTP.start(ENDPOINT.host, ENDPOINT.port, use_ssl: true, open_timeout: 5, read_timeout: 10) { |http| http.request(request) }
  rescue Timeout::Error, SocketError, SystemCallError, OpenSSL::SSL::SSLError => error
    raise Error, "Couldn't reach Loops: #{error.class}"
  end

  def self.api_key = setting(:api_key)
  def self.id_of(email) = setting(:"#{email}_id")
  def self.setting(name) = Rails.application.credentials.dig(:loops, name).presence || ENV["LOOPS_#{name.upcase}"].presence

  private_class_method :perform, :api_key, :id_of, :setting
end
