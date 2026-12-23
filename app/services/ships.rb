require "net/http"
require "json"

# Everything approved by any Hack Club program, from the public feed at ships.hackclub.com. Shows
# whether a repo was already paid for somewhere else, and what else its maker has shipped.
module Ships
  class Error < StandardError; end

  FEED = URI("https://ships.hackclub.com/api/v1/ysws_entries")
  OURS = "clanker"

  Entry = Data.define(:program, :code_url, :slack_id, :hours, :approved_on)

  # { same_repo: [entries], same_person: [entries] }, newest first.
  def self.lookup(code_url:, slack_id:)
    repo = normalize(code_url)
    others = entries.reject { |entry| entry.program.to_s.downcase == OURS }
    same_repo, rest = others.partition { |entry| repo && entry.code_url == repo }
    same_person = slack_id.present? ? rest.select { |entry| entry.slack_id == slack_id } : []
    newest = ->(list) { list.sort_by { |entry| entry.approved_on.to_s }.reverse }
    { same_repo: newest.(same_repo), same_person: newest.(same_person) }
  end

  # The feed is about 18 MB, so only the few fields we use are kept.
  def self.entries
    rows = Rails.cache.fetch("ships/entries", expires_in: 1.hour) do
      JSON.parse(download).map do |row|
        [ row["ysws"], normalize(row["code_url"]), slack_id(row["slack_id"]), row["hours"], day(row["approved_at"]) ]
      end
    end
    rows.map { |row| Entry.new(*row) }
  rescue JSON::ParserError, NoMethodError, TypeError
    raise Error, "Unreadable answer from Ships."
  end

  def self.normalize(url)
    url.to_s.strip.downcase.sub(/[?#].*/, "").sub(%r{\Ahttps?://(www\.)?}, "").sub(%r{/+\z}, "").delete_suffix(".git").presence
  end

  # Some rows hold the word "null".
  def self.slack_id(value) = value.to_s.strip.then { |id| id unless id.empty? || id == "null" }

  # Timestamps come in seconds or milliseconds.
  def self.day(stamp)
    return unless stamp.is_a?(Numeric)
    Time.at(stamp > 1e11 ? stamp / 1000 : stamp).utc.to_date.iso8601
  end

  def self.download
    response = Net::HTTP.start(FEED.host, FEED.port, use_ssl: true, open_timeout: 5, read_timeout: 30) { |http| http.get(FEED.request_uri) }
    raise Error, "Ships answered with an error (#{response.code})." unless response.is_a?(Net::HTTPSuccess)
    response.body
  rescue Timeout::Error, SocketError, SystemCallError, OpenSSL::SSL::SSLError
    raise Error, "Couldn't reach Ships."
  end
end
