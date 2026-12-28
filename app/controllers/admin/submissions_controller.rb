require "csv"

# The review queue and the page for reviewing one ship. Reviewers see the project and what they need
# to judge it. Names, emails, addresses, the CSV and the final check are for admins only.
class Admin::SubmissionsController < ApplicationController
  include ActiveStorage::SetCurrent
  before_action :require_reviewer!
  before_action :set_submission, except: [ :index, :next ]
  rescue_from Submission::Refused, with: :show_refusal

  TABS = {
    "waiting" => [ "Waiting", ->(_) { Submission.queue } ],
    "second" => [ "Second review", ->(_) { Submission.second_review } ],
    "approved" => [ "Final check", ->(_) { Submission.unpaid } ],
    "paid" => [ "Paid", ->(_) { Submission.paid } ],
    "sent_back" => [ "Sent back", ->(_) { Submission.rejected } ],
    "mine" => [ "My reviews", ->(user) { Submission.where(reviewed_by: user) } ]
  }.freeze
  SORTS = {
    "oldest" => [ "Longest wait", { created_at: :asc } ],
    "newest" => [ "Shortest wait", { created_at: :desc } ],
    "most_hours" => [ "Most hours", { tracked_seconds: :desc } ],
    "least_hours" => [ "Least hours", { tracked_seconds: :asc } ]
  }.freeze
  PER_PAGE = 50

  # The demo is shown in a frame, so this one page may frame other sites.
  content_security_policy(only: [ :show, :approve, :send_back, :escalate, :return_to_queue, :pay, :draft ]) do |policy|
    policy.frame_src "https:", "http:"
  end

  def index
    @tab = TABS.key?(params[:tab]) ? params[:tab] : "waiting"
    @counts = TABS.transform_values { |_, scope| scope.call(current_user).count }
    @sort = SORTS.key?(params[:sort]) ? params[:sort] : (%w[paid sent_back mine].include?(@tab) ? "newest" : "oldest")
    @query = params[:q].to_s.strip
    # Projects this person sent back before: they know what was wrong, so these are quickest for them.
    @sent_back_by_me = Submission.rejected.where(reviewed_by: current_user).distinct.pluck(:project_id)

    found = search(TABS[@tab].last.call(current_user))
    respond_to do |format|
      format.html do
        @found = found.count
        @page = [ params[:page].to_i, 1 ].max
        @submissions = found.includes(:reviewed_by, :claimed_by, project: [ :user, { screenshot_attachment: :blob } ])
          .order(SORTS[@sort].last).order(:id).limit(PER_PAGE).offset((@page - 1) * PER_PAGE)
      end
      format.csv do
        require_admin!
        rows = found.includes(:reviewed_by, :paid_by, project: [ :user, { screenshot_attachment: :blob } ]).order(:created_at)
        send_data unified_csv(rows), filename: "clanker-#{@tab}-#{Date.current.iso8601}.csv"
      end
    end
  end

  def show
    # Once per submission: after that the answer is saved.
    @submission.measure_hackatime! if @submission.pending? || @submission.unpaid?
    load_page
  end

  # The longest-waiting project that's free, isn't theirs and wasn't skipped in this session.
  def next
    skipped = Array(session[:skipped_submissions])
    skipped = (skipped | [ params[:skip].to_i ]).last(50) if params[:skip].present?
    session[:skipped_submissions] = skipped
    queue = Submission.queue.free_for(current_user).where.not(id: skipped)
    queue = queue.not_owned_by(current_user) unless Rails.env.development?
    submission = queue.order(:created_at).first
    return redirect_to(admin_submission_path(submission)) if submission
    session.delete(:skipped_submissions)
    redirect_to admin_root_path, notice: skipped.any? ? "That's everything, apart from what you skipped." : "Nothing left to review right now."
  end

  # --- Claims (called by review.js) ---

  def claim
    return head(:forbidden) unless @submission.open_to?(current_user)
    render json: claim_state(@submission.claim!(current_user, force: params[:force] == "true"))
  end

  def heartbeat
    render json: claim_state(@submission.heartbeat!(current_user))
  end

  def release
    @submission.release!(current_user)
    head :no_content
  end

  # --- Decisions ---

  def draft
    @submission.save_draft!(by: current_user, **verdict_params)
    redirect_to admin_submission_path(@submission), notice: "Draft saved."
  end

  def approve
    @submission.measure_hackatime!
    @submission.find_duplicates!
    @submission.approve!(by: current_user, **verdict_params)
    capture_event("project_approved", event_properties.merge(hours: @submission.approved_hours.to_f))
    redirect_to admin_root_path, notice: "Approved #{@submission.name}. #{Telescreen.on? ? "Telescreen checks the hours next, then an admin does the final check." : "An admin does the final check next."}"
  end

  def send_back
    for_good = params[:for_good] == "1"
    @submission.send_back!(by: current_user, feedback: params[:feedback].to_s.strip, for_good: for_good)
    capture_event("project_sent_back", event_properties.merge(for_good: for_good))
    redirect_to admin_root_path, notice: for_good ? "Rejected #{@submission.name} for good." : "Sent #{@submission.name} back."
  end

  def escalate
    @submission.escalate!(by: current_user, note: params[:note].to_s.strip)
    redirect_to admin_root_path, notice: "Sent #{@submission.name} to second review."
  end

  def return_to_queue
    @submission.return_to_queue!(by: current_user)
    redirect_to admin_submission_path(@submission), notice: "Back in the normal queue."
  end

  def pay
    if current_user.admin? && @submission.unpaid?
      @submission.measure_hackatime!
      @submission.find_duplicates!
    end
    @submission.pay!(by: current_user, hours: params[:approved_hours], note: params[:note].to_s.strip, justification: params[:justification], **evidence_params)
    capture_event("project_fulfilled", event_properties)
    redirect_to admin_root_path(tab: "approved"), notice: "Marked #{@submission.name} as paid."
  end

  def checklist
    return head(:forbidden) unless @submission.open_to?(current_user)
    items = Array(params[:items]).map(&:to_i).uniq.select { |item| item.between?(0, Submission::CHECKLIST.size - 1) }
    @submission.update!(checked_items: items.sort)
    head :no_content
  end

  # --- Panels ---

  def readme
    render_panel { { html: Github.readme(@submission.repo_url) } }
  end

  def github
    render_panel { { repo: Github.repo(@submission.repo_url) } }
  end

  def ships
    render_panel { { here: @submission.approved_here, ships: Ships.lookup(code_url: @submission.repo_url, slack_id: @submission.user.slack_id) } }
  end

  private

  def set_submission
    @submission = Submission.find(params[:id])
    # Not even to look: the page has other reviewers' notes and drafts about them.
    raise ActionController::RoutingError, "Not Found" unless @submission.reviewable_by?(current_user)
  end

  def load_page
    @project = @submission.project
    @maker = @project.user
    @open = @submission.open_to?(current_user)
    @ships = @project.submissions.order(:created_at).to_a
    # Ships and what was done with them, newest first.
    @history = (@ships.each_with_index.map { |ship, i| [ ship.created_at, ship, i ] } +
      ReviewEvent.where(submission: @ships).includes(:user).map { |event| [ event.created_at, event, nil ] }).sort_by(&:first).reverse
    # What the forms show: what was just typed if it was refused, otherwise what's saved.
    @form = {
      approved_hours: params[:approved_hours] || (@submission.unpaid? ? @submission.payable_hours : @submission.approved_hours || @submission.counted_hours).to_s,
      feedback: params[:feedback] || @submission.feedback,
      analysis: params[:analysis] || @submission.analysis,
      note: params[:note],
      justification: params[:justification] || @submission.full_justification,
      **Submission::EVIDENCE.index_with { |key| params[key] || @submission[key] }
    }
  end

  # Shows the page again with everything they typed still in it.
  def show_refusal(error)
    @submission.reload
    flash.now[:alert] = error.message
    load_page
    render :show, status: :unprocessable_entity
  end

  def verdict_params
    { hours: params[:approved_hours], feedback: params[:feedback].to_s.strip, analysis: params[:analysis].to_s.strip, **evidence_params }
  end

  # Only what the form had, so a missing field never wipes what's saved.
  def evidence_params = Submission::EVIDENCE.select { |key| params.key?(key) }.index_with { |key| params[key].to_s }

  def event_properties = { project_id: @submission.project_id, plan: @submission.plan, hours: @submission.tracked_hours.to_f }

  def claim_state(mine)
    @submission.reload
    holder = @submission.claimed_by if !mine && @submission.claimed_by_other?(current_user)
    { mine: mine, holder: holder&.display_name }
  end

  def render_panel
    render partial: "admin/submissions/#{action_name}", locals: yield
  rescue Github::Error, Ships::Error => error
    render html: helpers.tag.p(error.message, class: "dim")
  end

  def search(submissions)
    submissions = submissions.where(plan: params[:plan]) if Plan.keys.include?(params[:plan])
    submissions = submissions.where(project_id: @sent_back_by_me) if params[:again] == "1"
    return submissions if @query.blank?
    like = "%#{Submission.sanitize_sql_like(@query)}%"
    submissions.joins(project: :user).where(
      "submissions.name ILIKE :like OR submissions.repo_url ILIKE :like OR users.first_name ILIKE :like OR users.slack_id ILIKE :like OR submissions.project_id::text = :id",
      like: like, id: @query.delete_prefix("#"))
  end

  # Screenshot links in the CSV work for 7 days, long enough to import them somewhere else.
  # Columns named the way the Unified YSWS Database names them, plus a few of ours at the end.
  def unified_csv(submissions)
    CSV.generate do |csv|
      csv << [ "Code URL", "Playable URL", "First Name", "Last Name", "Email", "Screenshot", "Description",
               "Address (Line 1)", "Address (Line 2)", "City", "State / Province", "Country", "ZIP / Postal Code",
               "Birthday", "Override Hours Spent", "Override Hours Spent Justification",
               "Override Duplicate Justification", "Override Age Justification",
               "Slack ID", "Plan", "Plan Price", "Shipped At", "Approved At", "Paid At",
               "How did you hear about this?", "NPS Score", "What are we doing well?", "How can we improve?" ]
      submissions.each do |submission|
        project = submission.project
        user = project.user
        csv << safe_cells([ submission.repo_url, submission.playable_url, user.first_name, user.last_name, user.email,
                 (project.screenshot.url(expires_in: 7.days) if project.screenshot.attached?), submission.description,
                 user.address_line1, user.address_line2, user.city, user.state, user.country, user.postal_code,
                 user.birthday, (submission.unpaid? ? submission.payable_hours : submission.approved_hours || submission.counted_hours).to_f, (submission.full_justification if submission.approved?),
                 (submission.duplicate_reason if submission.approved?), (submission.age_reason if submission.approved?),
                 user.slack_id, submission.plan_info.name, submission.plan_info.price,
                 submission.created_at.iso8601, (submission.reviewed_at&.iso8601 if submission.approved?), submission.paid_at&.iso8601,
                 project.heard_from, project.nps_score, project.doing_well, project.improve ])
      end
    end
  end

  # People type these values. A cell starting with = + - or @ would run as a formula when the CSV
  # is opened in a spreadsheet, so those get a leading apostrophe.
  def safe_cells(cells)
    cells.map { |cell| cell.is_a?(String) && cell.match?(/\A[=+\-@\t\r]/) ? "'#{cell}" : cell }
  end
end
