require "net/http"
require "json"

# Reads a repo for the review page. Goes through Hack Club's gh-proxy when credentials have a key
# for it, otherwise straight to GitHub, which allows 60 requests an hour:
#
#   gh_proxy:
#     api_key: ...
module Github
  class Error < StandardError; end

  COMMITS = 100
  COMMITS_WITH_STATS = 30 # line counts take one request per commit, so only with a proxy key
  README_TAGS = (Rails::HTML5::SafeListSanitizer.allowed_tags.to_a +
    %w[table thead tbody tr th td details summary picture source s]).freeze
  README_ATTRIBUTES = %w[href src alt title width height align colspan rowspan open start].freeze

  # "owner/repo", or nil if it isn't a GitHub repo link. Both parts end up in request paths,
  # so they have to follow GitHub's own naming rules.
  def self.repo_path(url)
    match = url.to_s.match(%r{\Ahttps?://(?:www\.)?github\.com/([^/?#]+)/([^/?#]+)}i) or return
    owner, repo = match[1], match[2].delete_suffix(".git")
    return unless owner.match?(/\A[a-z0-9][a-z0-9-]{0,38}\z/i) && repo.match?(/\A[\w.-]{1,100}\z/) && !repo.match?(/\A\.+\z/)
    "#{owner}/#{repo}"
  end

  # The repo's details and newest commits.
  def self.repo(url)
    path = repo_path(url) or raise Error, "That isn't a GitHub repo link."
    Rails.cache.fetch("github/repo/#{path}", expires_in: 5.minutes) do
      info = JSON.parse(get("/repos/#{path}"))
      commits = commits(path)
      stats = proxy_key ? line_stats(path, commits.first(COMMITS_WITH_STATS).pluck("sha")) : {}
      {
        name: info["full_name"], description: info["description"], language: info["language"],
        license: info.dig("license", "spdx_id"), stars: info["stargazers_count"], forks: info["forks_count"],
        open_issues: info["open_issues_count"], fork: info["fork"],
        created_at: Time.iso8601(info["created_at"]), pushed_at: Time.iso8601(info["pushed_at"]),
        commits: commits.map do |commit|
          { message: commit.dig("commit", "message").to_s.lines.first.to_s.strip,
            author: commit.dig("author", "login") || commit.dig("commit", "author", "name") || "unknown",
            at: Time.iso8601(commit.dig("commit", "author", "date")), url: "https://github.com/#{path}/commit/#{commit["sha"]}",
            additions: stats.dig(commit["sha"], "additions"), deletions: stats.dig(commit["sha"], "deletions") }
        end
      }
    end
  rescue JSON::ParserError, ArgumentError, TypeError
    raise Error, "GitHub sent something unreadable."
  end

  # The README as HTML that's safe to put on the page, or nil if there isn't one. We render it
  # ourselves, because gh-proxy only passes on GitHub's JSON, never its finished HTML.
  def self.readme(url)
    path = repo_path(url) or raise Error, "That isn't a GitHub repo link."
    Rails.cache.fetch("github/readme-html/#{path}", expires_in: 5.minutes, skip_nil: true) do
      json = get("/repos/#{path}/readme", missing_ok: true)
      json && render(JSON.parse(json), path)
    end
  rescue JSON::ParserError, KeyError
    raise Error, "GitHub sent something unreadable."
  end

  # file: GitHub's description of the README, with its text in base64.
  def self.render(file, path)
    text = file.fetch("content").unpack1("m").force_encoding("UTF-8").scrub
    name = file.fetch("path")
    return "<pre>#{ERB::Util.html_escape(text)}</pre>" unless name.match?(/\.(md|markdown|mdown|mkdn?)\z/i)
    # Raw HTML is common in READMEs, so it's let through here and cleaned right after.
    html = Commonmarker.to_html(text, options: { render: { unsafe: true, hardbreaks: false }, extension: { header_ids: nil } },
      plugins: { syntax_highlighter: nil })
    folder = File.dirname(name)
    clean(html, path, folder == "." ? "" : "#{folder}/")
  end

  # Links and images in a README are relative to the folder it's in, or to the repo if they start with /.
  def self.clean(html, path, folder = "")
    safe = Rails::HTML5::SafeListSanitizer.new.sanitize(html, tags: README_TAGS, attributes: README_ATTRIBUTES)
    page = Nokogiri::HTML5.fragment(safe)
    page.css("img[src]").each { |img| img["src"] = absolute(img["src"], "https://raw.githubusercontent.com/#{path}/HEAD/", folder) }
    page.css("a[href]").each do |link|
      link["href"] = absolute(link["href"], "https://github.com/#{path}/blob/HEAD/", folder)
      link["target"] = "_blank"
      link["rel"] = "noopener nofollow"
    end
    page.to_html
  end

  def self.absolute(link, repo, folder)
    url = link.start_with?("/") ? URI.join(repo, link.delete_prefix("/")) : URI.join(repo + folder, link)
    url.is_a?(URI::HTTP) ? url.to_s : "#" # "/javascript:..." gets past the sanitizer as a relative link
  rescue URI::Error
    "#"
  end

  # An empty repo answers 409.
  def self.commits(path)
    JSON.parse(get("/repos/#{path}/commits?per_page=#{COMMITS}", missing_ok: true) || "[]")
  end

  # { sha => { "additions" => 1, "deletions" => 2 } }. A commit that can't be read is just left out.
  def self.line_stats(path, shas)
    shas.each_slice(10).flat_map do |slice|
      slice.map do |sha|
        Thread.new do
          [ sha, JSON.parse(get("/repos/#{path}/commits/#{sha}"))["stats"] ]
        rescue Error, JSON::ParserError
          nil
        end
      end.map(&:value)
    end.compact.to_h
  end

  def self.get(path, missing_ok: false)
    uri = URI((proxy_key ? "https://gh-proxy.hackclub.com/gh" : "https://api.github.com") + path)
    request = Net::HTTP::Get.new(uri, "Accept" => "application/vnd.github+json", "User-Agent" => "Clanker")
    request["X-API-Key"] = proxy_key if proxy_key
    response = perform(uri, request)
    return response.body.dup.force_encoding("UTF-8").scrub if response.is_a?(Net::HTTPSuccess)
    return nil if missing_ok && %w[404 409].include?(response.code)
    raise Error, case response.code
    when "404" then "Repo not found. It may be private or deleted."
    when "403", "429" then "GitHub's rate limit is used up. Try again later, or open the repo yourself."
    else "GitHub answered with an error (#{response.code})."
    end
  end

  def self.perform(uri, request)
    Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 5, read_timeout: 10) { |http| http.request(request) }
  rescue Timeout::Error, SocketError, SystemCallError, OpenSSL::SSL::SSLError
    raise Error, "Couldn't reach GitHub."
  end

  def self.proxy_key = Rails.application.credentials.dig(:gh_proxy, :api_key).presence

  private_class_method :render, :clean, :absolute, :commits, :line_stats, :get, :proxy_key
end
