require "csv"

# The review queue: look at each shipped project, approve it or send it back,
# then mark it once the plan has been paid for.
class Admin::ProjectsController < ApplicationController
  include ActiveStorage::SetCurrent
  before_action :require_admin!
  before_action :set_project, only: [ :approve, :send_back, :fulfill, :send_to_ari ]

  TABS = %w[waiting approved fulfilled].freeze

  def index
    @tab = TABS.include?(params[:tab]) ? params[:tab] : "waiting"
    @counts = TABS.index_with { |tab| Project.public_send(tab).count }
    @projects = Project.public_send(@tab).includes(:user, :reviewed_by).with_attached_screenshot.order(:shipped_at)

    respond_to do |format|
      format.html
      format.csv { send_data unified_csv(@projects), filename: "clanker-#{@tab}-#{Date.current.iso8601}.csv" }
    end
  end

  def approve
    return redirect_to(admin_projects_path, alert: "That project isn't waiting for review.") unless @project.shipped? && !@project.approved?
    return unless withdrawn_from_ari?
    @project.update!(approved_at: Time.current, reviewed_by: current_user, review_note: params[:note].presence, **NOT_ON_ARI)
    capture_event("project_approved", { project_id: @project.id, plan: @project.plan, hours: @project.hours })
    redirect_to admin_projects_path, notice: "Approved #{@project.name}."
  end

  # Un-ships the project and shows the note to its owner, who can fix it and ship again.
  def send_back
    return redirect_to(admin_projects_path, alert: "That project has already been paid for.") if @project.fulfilled?
    return redirect_to(admin_projects_path, alert: "Say what needs fixing, so they know.") if params[:note].blank?
    return unless withdrawn_from_ari?
    @project.update!(shipped_at: nil, approved_at: nil, reviewed_by: current_user, review_note: params[:note], **NOT_ON_ARI)
    capture_event("project_sent_back", { project_id: @project.id, plan: @project.plan })
    redirect_to admin_projects_path, notice: "Sent #{@project.name} back."
  end

  def fulfill
    return redirect_to(admin_projects_path(tab: "approved"), alert: "Approve it first.") unless @project.approved?
    @project.update!(fulfilled_at: Time.current)
    capture_event("project_fulfilled", { project_id: @project.id, plan: @project.plan })
    redirect_to admin_projects_path(tab: "approved"), notice: "Marked #{@project.name} as paid."
  end

  # For a ship that didn't reach Ari the first time.
  def send_to_ari
    return redirect_to(admin_projects_path, alert: "That project isn't waiting for review.") unless @project.shipped? && !@project.approved?
    submit_to_ari(@project)
    if @project.ari_error.present?
      redirect_to admin_projects_path, alert: "Couldn't send #{@project.name} to Ari: #{@project.ari_error}"
    else
      redirect_to admin_projects_path, notice: "Sent #{@project.name} to Ari."
    end
  end

  private

  # Deciding a project here means Ari's reviewers no longer decide it.
  NOT_ON_ARI = { ari_id: nil, ari_error: nil, ari_review: {}, approved_seconds: nil }.freeze

  def withdrawn_from_ari?
    Ari.withdraw(@project)
    true
  rescue Ari::Error => error
    redirect_to admin_projects_path, alert: "Nothing changed. #{@project.name} couldn't be taken off Ari: #{error.message}."
    false
  end

  def set_project
    @project = Project.find(params[:id])
  end

  # Screenshot links in the CSV work for 7 days, long enough to import them somewhere else.
  # Columns named the way the Unified YSWS Database names them, plus a few of ours at the end.
  def unified_csv(projects)
    CSV.generate do |csv|
      csv << [ "Code URL", "Playable URL", "First Name", "Last Name", "Email", "Screenshot", "Description",
               "Address (Line 1)", "Address (Line 2)", "City", "State / Province", "Country", "ZIP / Postal Code",
               "Birthday", "Override Hours Spent", "Override Hours Spent Justification",
               "Slack ID", "Plan", "Plan Price", "Shipped At", "Approved At", "Paid At",
               "How did you hear about this?", "NPS Score", "What are we doing well?", "How can we improve?" ]
      projects.each do |project|
        user = project.user
        csv << safe_cells([ project.repo_url, project.playable_url, user.first_name, user.last_name, user.email,
                 (project.screenshot.url(expires_in: 7.days) if project.screenshot.attached?), project.description,
                 user.address_line1, user.address_line2, user.city, user.state, user.country, user.postal_code,
                 user.birthday, project.credited_hours, justification(project),
                 user.slack_id, project.plan_info.name, project.plan_info.price,
                 project.shipped_at&.iso8601, project.approved_at&.iso8601, project.fulfilled_at&.iso8601,
                 project.heard_from, project.nps_score, project.doing_well, project.improve ])
      end
    end
  end

  # People type these values. A cell starting with = + - or @ would run as a formula when the CSV
  # is opened in a spreadsheet, so those get a leading apostrophe.
  def safe_cells(cells)
    cells.map { |cell| cell.is_a?(String) && cell.match?(/\A[=+\-@\t\r]/) ? "'#{cell}" : cell }
  end

  def justification(project)
    [ "#{project.hours} hours tracked by Hackatime on #{"project".pluralize(project.hackatime_projects.size)} #{project.hackatime_projects.map { |name| "\"#{name}\"" }.to_sentence} since #{Clanker::START_DATE.iso8601}.",
      ("Reviewed by #{project.reviewed_by.display_name}." if project.reviewed_by),
      ari_justification(project),
      project.review_note.presence ].compact.join(" ")
  end

  # What Ari's reviewer wrote about the hours.
  def ari_justification(project)
    return if project.ari_review.blank?
    details = project.ari_review["justification"] || {}
    [ "Reviewed on Ari#{", which approved #{project.credited_hours} hours" if project.approved_seconds}.",
      details["technical_features"], details["deflation_reason"] ].compact_blank.join(" ")
  end
end
