module ApplicationHelper
  def record_sessions? = !controller_path.start_with?("admin/")

  # What analytics_controller.js needs. Without a real token PostHog is never loaded.
  def analytics_data
    values = { recording: record_sessions?, plausible: Rails.env.production? }
    if (token = Clanker.posthog_token)
      values.merge!(token: token, host: ENV["POSTHOG_HOST"].presence || "https://us.i.posthog.com")
      values.merge!(person: current_user.posthog_distinct_id, properties: current_user.posthog_properties) if current_user
      values[:reset] = true if flash[:posthog_reset]
    end
    { controller: "analytics", **values.transform_keys { |key| "analytics-#{key}-value" } }
  end

  def time_left
    case Clanker.days_left
    when 0 then "Last day!"
    when 1 then "1 day left."
    else "#{Clanker.days_left} days left."
    end
  end

  # Apps that open links in their own built-in browser, by what they call themselves.
  IN_APP_BROWSERS = { "Instagram" => /Instagram/, "Threads" => /Barcelona/, "Facebook" => /FBAN|FBAV|FB_IAB/, "Snapchat" => /Snapchat/,
    "TikTok" => /musical_ly|BytedanceWebview|TikTok/ }.freeze

  # The name of the app this page is stuck in, if any. Only on phones, where leaving the app can close the page.
  def in_app_browser
    IN_APP_BROWSERS.find { |_, pattern| request.user_agent.to_s.match?(pattern) }&.first if phone?
  end

  def android? = request.user_agent.to_s.include?("Android")

  # Opens a page of ours in an Android phone's real browser instead of the app's. iPhones have no link for this.
  def outside_app_url(url)
    scheme, rest = url.split("://", 2)
    "intent://#{rest}#Intent;scheme=#{scheme};end"
  end

  # A link straight to Hack Club's login. It always works where they are: Instagram on iPhone ignores links that open
  # Safari, so a button like that does nothing. start/_email says how to get to a real browser if the login fails.
  def signup_link(text, **options) = link_to(text, login_path, rel: "nofollow", data: { turbo: false }, **options)

  # Hack Club's "How To Set Up Hackatime", the video Hackatime's own setup shows, and where each part starts in seconds.
  HACKATIME_VIDEO = "https://www.youtube-nocookie.com/embed/grriwsX5mIo"
  HACKATIME_VIDEO_PARTS = { "Windows" => 54, "Mac" => 219, "Linux" => 378, "Codespaces (in your browser)" => 557 }.freeze

  def hackatime_video_url(start = hackatime_video_start) = "#{HACKATIME_VIDEO}?#{{ rel: 0, start: start }.to_query}"

  # The part for the computer they're on. Phones say they're Macs or Linux too, so they get the beginning.
  def hackatime_video_start
    return 0 if phone?
    case request.user_agent.to_s
    when /Windows/ then HACKATIME_VIDEO_PARTS["Windows"]
    when /Macintosh/ then HACKATIME_VIDEO_PARTS["Mac"]
    when /CrOS/ then HACKATIME_VIDEO_PARTS["Codespaces (in your browser)"]
    when /Linux/ then HACKATIME_VIDEO_PARTS["Linux"]
    else 0
    end
  end

  SLACK_JOIN = "https://hackclub.com/slack"
  SLACK_CHANNEL = "https://hackclub.slack.com/archives/C09M5FNQN0Y" # #clankers

  # Where to get help. The channel's link is a dead end for people who aren't in the Slack yet, so they get told to join.
  def slack_channel
    channel = link_to("#clankers", SLACK_CHANNEL, target: "_blank", rel: "noopener")
    return channel if current_user&.slack_id.present?
    safe_join([ channel, " on Slack (", link_to("join here", SLACK_JOIN, target: "_blank", rel: "noopener"), " first)" ])
  end

  # A looping Orpheus drawing (see art/orpheus), or a still one for people who don't want things to move.
  def orpheus_scene(name, alt:)
    tag.picture do
      tag.source(srcset: image_path("orpheus/#{name}-still.webp"), media: "(prefers-reduced-motion: reduce)") +
        image_tag("orpheus/#{name}.webp", alt: alt, width: 500, height: 300, loading: "lazy")
    end
  end

  # The face Orpheus makes on the projects page, and what they say. The most useful thing to hear comes first.
  def orpheus_greeting(projects, guide: nil)
    name = current_user.display_name
    open = projects.reject { |project| project.shipped? || project.rejected_for_good? || project.too_late? }
    if guide
      { hackatime: [ "talk", "this part's important!" ], code: [ "rest", "go on, type something" ],
        hours: [ "glad", "keep going, #{name}!" ], ship: [ "talk", "it's ready. ship it!" ] }.fetch(guide.current, [ "glad", "hi, #{name}!" ])
    elsif open.any?(&:sent_back?) then [ "rest", "so close! check your note" ]
    elsif open.any? && !current_user.hackatime_connected? then [ "talk", "psst, start here!" ]
    elsif open.any?(&:ready?) then [ "talk", "it's ready. ship it!" ]
    elsif open.any? then [ "glad", "keep going, #{name}!" ]
    elsif projects.any?(&:fulfilled?) then [ "laugh", "you did it!" ]
    elsif projects.any?(&:shipped?) then [ "laugh", "you shipped it!" ]
    else [ "wink", "hi, #{name}!" ]
    end
  end

  # One line of the "get these ready" list, ticked off or not.
  def ready_item(done, &block)
    tag.li(class: ("done" if done)) do
      tag.span(done ? "✓" : "", class: "mark", "aria-hidden": true) + tag.span(done ? "Done: " : "Still needed: ", class: "sr") + tag.span(&block)
    end
  end

  # "3h ago", with the exact time on hover.
  def ago(time)
    seconds = Time.current - time
    tag.time(seconds < 60 ? "just now" : "#{duration(seconds)} ago", datetime: time.iso8601, title: time.utc.strftime("%b %-d, %Y, %H:%M UTC"))
  end

  # 90000 => "1d 1h"
  def duration(seconds)
    minutes = seconds.to_i / 60
    return "#{minutes}m" if minutes < 60
    return "#{minutes / 60}h #{minutes % 60}m" if minutes < 24 * 60
    days = minutes / 1440
    return "#{days / 365}y #{days % 365 / 30}mo" if days >= 365
    days < 7 ? "#{days}d #{minutes % 1440 / 60}h" : "#{days}d"
  end

  # People's links come from a form, so only ever link to web addresses.
  def outside_link(url, text = url)
    return "none" if url.blank?
    url.match?(Project::LINK) ? link_to(text, url, target: "_blank", rel: "noopener nofollow") : url
  end

  # What to put in the demo frame. YouTube only allows its embed address.
  def demo_frame_url(url)
    return unless url.to_s.match?(Project::LINK)
    id = url[%r{\Ahttps?://(?:(?:www\.|m\.)?youtube\.com/(?:watch\?(?:.*&)?v=|shorts/|embed/)|youtu\.be/)([\w-]{6,20})}, 1]
    id ? "https://www.youtube.com/embed/#{id}" : url
  end

  # A review's screen recording, if it has one. The number makes browsers notice a new one.
  def recording_video(submission)
    return unless submission.recording.attached?
    tag.video(src: submission_recording_path(submission, v: submission.recording.blob_id), controls: true, preload: "metadata", class: "recording")
  end

  # Shows Slack markup roughly the way Slack does: links, *bold*, _italic_, `code`, quotes and our one emoji.
  def slack_text(text)
    html = text.split(/(<https?:[^|>]+\|[^>]+>)/).map do |part|
      if (link = part.match(/\A<([^|>]+)\|([^>]+)>\z/))
        link_to(link[2], link[1], target: "_blank", rel: "noopener")
      else
        ERB::Util.html_escape_once(part).gsub(/(?<!\w)\*([^*\n]+)\*(?!\w)/, '<b>\1</b>').gsub(/(?<!\w)_([^_\n]+)_(?!\w)/, '<i>\1</i>')
          .gsub(/`([^`\n]+)`/, '<code>\1</code>').gsub(/^&gt; ?/, '<span class="quote" aria-hidden="true"></span>').gsub(":tada:", "\u{1F389}")
      end
    end
    html.join.html_safe
  end
end
