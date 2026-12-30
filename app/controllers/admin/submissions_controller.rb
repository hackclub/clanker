require "csv"

# The review queue and the page for reviewing one ship. Reviewers see the project and what they need
# to judge it. Names, emails, addresses, the CSV and the final check are for admins only.
class Admin::SubmissionsController < ApplicationController
  include ActiveStorage::SetCurrent
  before_action :require_reviewer!
  before_action :set_submission, except: [ :index, :next, :drafts, :untold, :tell_untold ]
  before_action :require_admin!, only: [ :untold, :tell_untold ]
  rescue_from Submission::Refused, with: :show_refusal
  helper_method :form_values

  TABS = {
    "waiting" => [ "Waiting", ->(_) { Submission.queue } ],
    "second" => [ "Second review", ->(_) { Submission.second_review } ],
    "fraud" => [ "Pending fraud", ->(_) { Submission.fraud_pending } ],
    "approved" => [ "Pending fulfillment", ->(_) { Submission.unpaid } ],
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
  # Claude's drafts by what it would do. Send backs first: those makers have something to fix.
  DRAFTS = { "rejected" => "Would send back", "approved" => "Would approve" }.freeze
  DRAFTS_PER_PAGE = 10

  # The demo is shown in a frame, so this one page may frame other sites.
  content_security_policy(only: [ :show, :approve, :send_back, :escalate, :return_to_queue, :clear_fraud, :pay, :draft ]) do |policy|
    policy.frame_src "https:", "http:"
  end

  def index
    @tab = TABS.key?(params[:tab]) ? params[:tab] : "waiting"
    @counts = TABS.transform_values { |_, scope| scope.call(current_user).count }
    @sort = SORTS.key?(params[:sort]) ? params[:sort] : (%w[paid sent_back mine].include?(@tab) ? "newest" : "oldest")
    @drafts = drafts_for_me.values.sum(&:count)
    @untold = current_user.admin? ? ReviewEvent.never_told.count : 0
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
        @not_told = ReviewEvent.not_told.where(submission: @submissions.map(&:id)).pluck(:submission_id)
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

  # Claude's drafts on one page, each with its own form, so a person can check and decide them one after another.
  def drafts
    found = drafts_for_me
    @counts = found.transform_values(&:count)
    @outcome = DRAFTS.key?(params[:outcome]) ? params[:outcome] : @counts.key(@counts.values.find(&:positive?)) || DRAFTS.keys.first
    @submissions = found[@outcome].includes(project: [ :user, :submissions, { screenshot_attachment: :blob } ]).order(:created_at, :id).limit(DRAFTS_PER_PAGE)
  end

  # Makers approved before Clanker sent DMs and emails, who still have to hear about it.
  def untold
    @events = ReviewEvent.never_told.includes(submission: [ { project: :user }, { recording_attachment: :blob } ]).order(:id)
    @failed = ReviewEvent.with_dm.where("dm_error IS NOT NULL OR email_error IS NOT NULL").includes(:submission).order(:id)
  end

  def tell_untold
    count = ReviewEvent.never_told.count
    TellApprovedMakersJob.perform_later(projects_url) if count.positive?
    redirect_to untold_admin_submissions_path, notice: count.positive? ? "Sending #{helpers.pluralize(count, "message")}, one at a time. Reload in a minute to see how it went." : "Everyone's been told already."
  end

  # --- Claims (called by claim_controller.js) ---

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

  # --- The screen recording, the DM and the email ---

  def recording
    return render(plain: "You can't change this review.", status: :forbidden) unless @submission.open_to?(current_user)
    return render(plain: "Pick a video first.", status: :unprocessable_entity) unless params[:recording].is_a?(ActionDispatch::Http::UploadedFile)
    # By what's in it, not its name: a renamed file would reach the maker as a broken video.
    unless Submission::RECORDING_TYPES.include?(Marcel::MimeType.for(params[:recording].tempfile))
      return render(plain: "That isn't an MP4, WebM or MOV video.", status: :unprocessable_entity)
    end
    if @submission.recording.attach(params[:recording])
      head :no_content
    else
      render plain: @submission.errors.full_messages.to_sentence, status: :unprocessable_entity
    end
  end

  # What the confirm window shows. Makes the verdict and undoes it, so it finds the same problems
  # and writes the same DM as the real thing.
  def preview
    text = nil
    gather_evidence if params[:decision] == "approve"
    Submission.transaction do
      text = decide!(params[:decision]).dm_text
      raise ActiveRecord::Rollback
    end
    @submission.reload
    render partial: "dm_preview", formats: [ :html ], locals: { text: text } # our JavaScript asks for JSON everywhere
  rescue Submission::Refused => error
    render plain: error.message, status: :unprocessable_entity
  end

  def resend_dm
    event = @submission.events.with_dm.order(:id).last
    if event.nil? || event.dm_sent_at || event.dm_sending?
      return redirect_to(admin_submission_path(@submission), alert: "There's no unsent DM here.")
    end
    ReviewDmJob.perform_later(event)
    redirect_to admin_submission_path(@submission), notice: "Sending the DM. Reload in a minute to see if it worked."
  end

  def resend_email
    event = @submission.events.with_dm.order(:id).last
    if event.nil? || event.email_sent_at || event.email_sending?
      return redirect_to(admin_submission_path(@submission), alert: "There's no unsent email here.")
    end
    ReviewEmailJob.perform_later(event)
    redirect_to admin_submission_path(@submission), notice: "Sending the email. Reload in a minute to see if it worked."
  end

  # --- Decisions ---

  def draft
    @submission.save_draft!(by: current_user, **verdict_params)
    redirect_to admin_submission_path(@submission), notice: "Draft saved."
  end

  def approve
    decide_and_tell!("approve")
    capture_event("project_approved", event_properties.merge(hours: @submission.approved_hours.to_f))
    return show_decided if from_drafts?
    redirect_to admin_root_path, notice: "Approved #{@submission.name}. #{"Telescreen checks the hours next. " if Telescreen.on?}It's now pending fraud and pending fulfillment."
  end

  def send_back
    decide_and_tell!("send_back")
    for_good = @submission.verdict.action == "rejected_for_good"
    capture_event("project_sent_back", event_properties.merge(for_good: for_good))
    return show_decided if from_drafts?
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

  def clear_fraud
    @submission.clear_fraud!(by: current_user)
    redirect_to admin_submission_path(@submission), notice: "Fraud check cleared. It's still pending fulfillment."
  end

  def pay
    if current_user.admin? && @submission.unpaid? && !@submission.fraud_pending?
      gather_evidence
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

  # Approves or sends back, with the DM saved next to the verdict. Returns the verdict.
  def decide!(decision)
    case decision
    when "approve"
      Submission.transaction { @submission.approve!(by: current_user, **verdict_params); save_dm }
    when "send_back"
      Submission.transaction do
        @submission.send_back!(by: current_user, feedback: params[:feedback].to_s.strip, for_good: params[:for_good] == "1")
        save_dm
      end
    else
      raise ActionController::BadRequest, "Unknown decision"
    end
    @submission.verdict
  end

  def save_dm = @submission.verdict.tap { |verdict| verdict.update!(dm_text: verdict.compose_dm(projects_url: projects_url)) }

  # The maker hears about it on Slack and by email. Neither can undo the verdict.
  def decide_and_tell!(decision)
    gather_evidence if decision == "approve"
    verdict = decide!(decision)
    ReviewDmJob.perform_later(verdict)
    ReviewEmailJob.perform_later(verdict)
  end

  # Not their own projects, or ones someone has open right now.
  def drafts_for_me
    free = Submission.free_for(current_user)
    free = free.not_owned_by(current_user) unless Rails.env.development?
    DRAFTS.keys.index_with { |outcome| Submission.claude_drafts(outcome).merge(free) }
  end

  # Whether a card on the drafts page sent this. Only that card gets replaced, so what's typed in the others stays.
  def from_drafts? = turbo_frame_request_id == helpers.dom_id(@submission, :draft)

  def show_decided = render(partial: "draft_decided", locals: { submission: @submission })

  # Asks other services, so never inside a transaction. The answers are saved.
  def gather_evidence
    @submission.measure_hackatime!
    @submission.find_duplicates!
  end

  def load_page
    @project = @submission.project
    @maker = @project.user
    @open = @submission.open_to?(current_user)
    @dm = @submission.events.with_dm.order(:id).last
    @ships = @project.submissions.order(:created_at).to_a
    # Ships and what was done with them, newest first.
    @history = (@ships.each_with_index.map { |ship, i| [ ship.created_at, ship, i ] } +
      ReviewEvent.where(submission: @ships).includes(:user).map { |event| [ event.created_at, event, nil ] }).sort_by(&:first).reverse
    @form = form_values(@submission)
  end

  # What the forms show: what was just typed if it was refused, otherwise what's saved.
  def form_values(submission)
    {
      approved_hours: params[:approved_hours] || (submission.unpaid? ? submission.payable_hours : submission.approved_hours || submission.counted_hours).to_s,
      feedback: params[:feedback] || submission.feedback,
      analysis: params[:analysis] || submission.analysis,
      note: params[:note],
      justification: params[:justification] || submission.full_justification,
      **Submission::EVIDENCE.index_with { |key| params[key] || submission[key] }
    }
  end

  # Shows the page again with everything they typed still in it.
  def show_refusal(error)
    @submission.reload
    return render(partial: "draft_card", locals: { submission: @submission, problem: error.message }, status: :unprocessable_entity) if from_drafts?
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
    show_panel render_to_string(partial: "admin/submissions/#{action_name}", locals: yield)
  rescue Github::Error, Ships::Error => error
    show_panel helpers.tag.p(error.message, class: "dim")
  end

  # Each panel is a Turbo Frame that the page fills in once it's open.
  def show_panel(html)
    render html: helpers.turbo_frame_tag("panel_#{action_name}") { html }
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
