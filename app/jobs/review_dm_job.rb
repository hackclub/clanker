# Sends a verdict's DM. Uploading the video to Slack takes a while, so the reviewer doesn't wait for it.
class ReviewDmJob < ApplicationJob
  def perform(event) = event.deliver_dm!
end
