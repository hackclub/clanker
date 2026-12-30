# Tells everyone who was approved before Clanker sent DMs and emails. Started by hand from the review pages, and
# safe to start again: it only picks people who have no message yet. One after another, so Slack and Loops keep up.
class TellApprovedMakersJob < ApplicationJob
  def perform(projects_url)
    ReviewEvent.never_told.order(:id).each do |event|
      event.tell_late!(projects_url: projects_url)
    rescue StandardError => error
      Rails.error.report(error) # One bad message shouldn't stop the rest.
    end
  end
end
