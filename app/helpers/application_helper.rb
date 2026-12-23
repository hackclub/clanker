module ApplicationHelper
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
end
