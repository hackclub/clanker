# Sends a verdict's email. Apart from the DM, so one failing doesn't stop the other.
class ReviewEmailJob < ApplicationJob
  def perform(event) = event.deliver_email!
end
