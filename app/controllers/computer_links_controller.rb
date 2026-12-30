# Emails someone on their phone the link that lets them carry on from their computer (/continue). The link itself is in the
# email's template in Loops.
class ComputerLinksController < ApplicationController
  before_action :require_user!
  rate_limit to: 3, within: 10.minutes, by: -> { current_user.id },
    with: -> { redirect_to projects_path, alert: "That's a few tries in a row. Check your inbox and spam folder, or try again in 10 minutes." }

  # Only ever to the address on their own account.
  def create
    project = Onboarding.for(current_user, current_user.projects.to_a)&.project
    return redirect_to projects_path unless project && current_user.email.present?

    # Loops puts variables in as HTML, and this one is in the subject too, where escaping would show.
    Loops.deliver(:computer_link, to: current_user.email, projectName: project.name.delete("<>"), planName: project.plan_info.name)
    capture_event("computer_link_sent")
    redirect_to projects_path, notice: "Sent! Now open the email on your computer."
  rescue Loops::Error => error
    Rails.logger.error("Computer link not sent to user #{current_user.id}: #{error.message}")
    Rails.error.report(error, handled: true)
    redirect_to projects_path, alert: "The email didn't send. Try again, or send the link another way below."
  end
end
