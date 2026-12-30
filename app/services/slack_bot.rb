require "net/http"
require "json"

# Sends DMs as Clanker's Slack bot. The bot needs the scopes chat:write, files:write and im:write,
# and its token in Rails credentials:
#
#   slack:
#     bot_token: xoxb-...
module SlackBot
  class Error < StandardError; end

  def self.token = Rails.application.credentials.dig(:slack, :bot_token)
  def self.configured? = token.present?

  # Slack's own escaping, so what people type can't turn into links or @channel.
  def self.escape(text) = text.to_s.gsub("&", "&amp;").gsub("<", "&lt;").gsub(">", "&gt;")

  # One message with the text and, if there is one, the video (an attached Active Storage file).
  def self.dm(slack_id, text, video: nil)
    raise Error, "Slack isn't set up: credentials have no slack.bot_token" unless configured?
    raise Error, "They have no Slack ID" if slack_id.blank?
    channel = call("conversations.open", users: slack_id).dig("channel", "id")
    return call("chat.postMessage", channel: channel, text: text, unfurl_links: false) unless video

    upload = call("files.getUploadURLExternal", filename: video.filename.to_s, length: video.byte_size)
    video.blob.open { |file| put_file(upload.fetch("upload_url"), file) }
    call("files.completeUploadExternal", channel_id: channel, initial_comment: text,
      files: [ { id: upload.fetch("file_id"), title: "Your review" } ].to_json)
  end

  def self.call(method, **params)
    request = Net::HTTP::Post.new("/api/#{method}")
    request["Authorization"] = "Bearer #{token}"
    request.set_form_data(params)
    data = JSON.parse(send_request(URI("https://slack.com"), request).body)
    raise Error, "Slack said #{data["error"]} (#{method})" unless data["ok"]
    data
  rescue JSON::ParserError
    raise Error, "Unreadable answer from Slack (#{method})"
  end
  private_class_method :call

  def self.put_file(url, file)
    uri = URI(url)
    request = Net::HTTP::Post.new(uri)
    request["Content-Type"] = "application/octet-stream"
    request.content_length = file.size
    request.body_stream = file
    response = send_request(uri, request, timeout: 120)
    raise Error, "Slack didn't take the video (HTTP #{response.code})" unless response.is_a?(Net::HTTPSuccess)
  end
  private_class_method :put_file

  def self.send_request(uri, request, timeout: 15)
    Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 5, read_timeout: timeout, write_timeout: timeout) { |http| http.request(request) }
  rescue Timeout::Error, SocketError, SystemCallError, IOError, OpenSSL::SSL::SSLError => error
    raise Error, "Couldn't reach Slack: #{error.class}"
  end
  private_class_method :send_request
end
