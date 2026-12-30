class ProjectsController < ApplicationController
  STARTED = 15.minutes.to_i # tracked time that means it's working, and not just Hackatime's own test

  before_action :require_user!
  rate_limit to: 30, within: 1.minute, only: [ :create, :update, :ship, :feedback, :sync ],
    with: -> { redirect_to projects_path, alert: "Slow down a little and try again." }
  before_action :set_project, only: [ :show, :edit, :update, :ship_form, :ship, :feedback_form, :feedback ]
  before_action :refuse_if_shipped, only: [ :edit, :update, :ship_form, :ship ]
  before_action :load_hackatime, only: [ :new, :create, :edit, :update ]

  def index
    @projects = current_user.projects.includes(submissions: { recording_attachment: :blob }).with_attached_screenshot.order(created_at: :desc)
    refresh_identity if params[:refresh] == "identity" # back from Hack Club Auth's age check
    sync_projects(@projects) if @projects.any? { |project| stale?(project) }
    building = @projects.select { |project| !project.shipped? && !project.rejected_for_good? && project.hackatime_projects.any? }
    @streak = Streak.new(@projects, today: their_today) if building.any? && !Clanker.closed?
    @pickable = pickable_hackatime_projects
    @onboarding = Onboarding.for(current_user, @projects)
    # On a phone there's nothing left to do once a step needs a computer, unless Hackatime already has something to pick.
    @handoff = @onboarding&.needs_computer? && @pickable.blank? && phone? && params[:steps] != "all"
  end

  def new
    @project = current_user.projects.new(plan: picked_plan&.key || Plan.keys.first)
  end

  def create
    @project = current_user.projects.new(project_params)
    apply_hackatime(@project, @totals)
    if @project.save
      session.delete(:plan)
      capture_progress(@project, seconds: 0, ready: false)
      capture_event("project_created", { project_id: @project.id, plan: @project.plan,
        hackatime_project_count: @project.hackatime_projects.size })
      redirect_to projects_path, notice: "Project created."
    else
      render :new, status: :unprocessable_entity
    end
  end

  # There's no separate project page. Reloading after a refused edit lands here.
  def show
    redirect_to edit_project_path(@project)
  end

  def edit
  end

  def update
    first_pick, before = @project.hackatime_projects.empty?, progress(@project)
    @project.assign_attributes(project_params)
    apply_hackatime(@project, @totals)
    first_pick &&= @project.hackatime_projects.any?
    if @project.save
      capture_progress(@project, **before)
      capture_event("hackatime_project_picked", { project_id: @project.id, plan: @project.plan,
        hackatime_project_count: @project.hackatime_projects.size }) if first_pick
      redirect_to projects_path, notice: (first_pick ? "Your hours are being counted now." : "Project saved.")
    else
      render :edit, status: :unprocessable_entity
    end
  end

  def sync
    if !current_user.hackatime_connected?
      redirect_to projects_path, alert: "Link Hackatime first."
      return
    end
    projects = current_user.projects.to_a
    before = projects.sum(&:plan_seconds)
    if sync_projects(projects)
      gained = projects.sum(&:plan_seconds) - before
      redirect_to projects_path, notice: (gained >= 60 ? "#{helpers.duration(gained)} more since the last check!" :
        "Checked. No new time yet. Keep coding, it can take a few minutes to show up.")
    else
      redirect_to projects_path, alert: "Couldn't reach Hackatime just now. Try again in a minute."
    end
  end

  # The last step: project details, plus a check that the person's Hack Club account has
  # the name, birthday and address every YSWS submission needs.
  def ship_form
    return unless shippable?
    check_identity
    capture_event("ship_page_opened", { project_id: @project.id, plan: @project.plan,
      age_check: current_user.verification_status.presence || "not_started", has_address: current_user.address? })
  end

  # Whatever is filled in gets saved, shipped or not: the age check and the address are on another site,
  # and going there used to lose it.
  def ship
    return save_and_go if params[:then].present?
    return unless shippable?

    @project.assign_attributes(ship_project_params)
    @project.save
    project_ok = @project.valid?(:ship)
    user_ok = current_user.valid?(:ship)

    if project_ok && user_ok
      Project.transaction do
        current_user.save!
        @project.ship!
      end
      capture_event("project_shipped", { project_id: @project.id, plan: @project.plan, kind: @project.kind, hours: @project.hours })
      PostHogLogs.info("project shipped", project_id: @project.id, plan: @project.plan, posthogDistinctId: current_user.posthog_distinct_id)
      redirect_to feedback_project_path(@project), notice: "Shipped! We'll review it. Check your projects page for the result."
    else
      check_identity
      render :ship_form, status: :unprocessable_entity
    end
  rescue ActiveRecord::RecordNotUnique # pressed twice
    redirect_to projects_path, notice: "Already shipped."
  end

  # Right after shipping: four quick questions about Clanker, answered once per project.
  def feedback_form
    redirect_to projects_path unless @project.shipped? && !@project.feedback_given?
  end

  def feedback
    return redirect_to(projects_path) unless @project.shipped? && !@project.feedback_given?
    @project.assign_attributes(params.expect(project: [ :heard_from, :nps_score, :doing_well, :improve ]))
    if @project.save(context: :feedback)
      capture_event("feedback_submitted", { project_id: @project.id, plan: @project.plan,
        nps_score: @project.nps_score, heard_from: @project.heard_from })
      redirect_to survey_path, notice: "Thanks!"
    else
      render :feedback_form, status: :unprocessable_entity
    end
  end

  private

  def set_project
    @project = current_user.projects.find(params[:id])
  end

  def refuse_if_shipped
    return redirect_to(projects_path, alert: "That project was rejected for good, so it can't be changed or shipped.") if @project.rejected_for_good?
    redirect_to projects_path, alert: "That project is already shipped, so it can't be changed." if @project.shipped?
  end

  # The ship page's other buttons: save it half-finished, then go where the button says.
  def save_and_go
    if @project.update(ship_project_params)
      case params[:then]
      when "verify" then redirect_to Providers.hack_club_verify_url(ship_project_url(@project)), allow_other_host: true
      when "address" then redirect_to Providers.hack_club_address_url(ship_project_url(@project)), allow_other_host: true
      when "later" then redirect_to projects_path, notice: "Saved. Ship it whenever you're ready."
      else redirect_to ship_project_path(@project), notice: "Saved."
      end
    else
      check_identity
      render :ship_form, status: :unprocessable_entity
    end
  end

  # What their Hack Club account is still missing.
  def check_identity
    current_user.valid?(:ship)
    @identity_problems = current_user.errors.full_messages
    current_user.errors.clear
  end

  # Re-checks the hours with Hackatime, then explains what's missing if the project can't ship yet.
  def shippable?
    if @project.too_late?
      redirect_to projects_path, alert: "Shipping closed on #{Clanker::DEADLINE.strftime("%B %-d")}, so new projects can't be shipped any more."
      return false
    end
    # Logins from before we stored a Hack Club Auth token have no way to fetch name, address or birthday.
    if current_user.hca_token.blank? && !current_user.dev?
      redirect_to login_path, allow_other_host: true
      return false
    end
    sync_projects([ @project ])
    refresh_identity
    problem =
      if current_user.hackatime_banned?
        "Your Hackatime account is banned, so its hours can't be used here. Ask in #clankers on Slack if you think that's a mistake."
      elsif !@project.ready? && !test_ship?
        "Not yet: you need #{@project.hours_needed} hours and you have #{@project.hours}#{" (AI coding counts for a third)" if @project.ai_seconds.to_i.positive?}."
      end
    redirect_to projects_path, alert: problem if problem
    problem.nil?
  end

  # Development only: lets you try the ship form without doing the hours.
  def test_ship? = Rails.env.development?
  helper_method :test_ship?

  def project_params
    params.expect(project: [ :name, :description, :repo_url, :kind, :playable_url, :plan, :screenshot, hackatime_projects: [] ])
  end

  def ship_project_params
    params.expect(project: [ :description, :repo_url, :kind, :playable_url, :screenshot ])
  end

  # Pull the latest name, birthday and address from Hack Club Auth, so fixes made there show up here.
  def refresh_identity
    return if current_user.dev?
    current_user.apply_identity(Providers.hack_club_identity(current_user.hca_token))
    current_user.save!
  rescue OauthClient::Error, KeyError, SocketError, SystemCallError, Timeout::Error => error
    Rails.logger.warn("Hack Club Auth refresh failed: #{error.message}")
    @identity_stale = true
  end

  def stale?(project)
    !project.shipped? && project.hackatime_projects.any? && (project.synced_at.nil? || project.synced_at < 2.minutes.ago)
  end

  # For the project form: time per Hackatime project since the start date.
  # Only projects with time since then can be picked.
  def load_hackatime
    @totals = fetch_stats || {}
    @hackatime_names = @totals.keys
  end

  # For projects that don't count any hours yet: what Hackatime has seen, most time first, as [ name, seconds ].
  # Leaves out what already counts toward another project. nil if there's nothing to pick for, or no answer.
  def pickable_hackatime_projects
    return if @projects.none? { |project| !project.shipped? && !project.rejected_for_good? && project.hackatime_projects.empty? }
    fetch_stats&.except(*@projects.flat_map(&:hackatime_projects))&.sort_by { |_, seconds| -seconds }
  end

  # Returns { "project name" => seconds since the start date }, or nil if Hackatime can't be reached.
  # Asks at most once per request.
  def fetch_stats
    return @stats if defined?(@stats)
    @stats = load_stats
  end

  def load_stats
    return nil unless current_user.hackatime_connected?
    stats = Providers.hackatime_stats(current_user)
    current_user.update(hackatime_trust_level: stats[:trust_level]) if stats[:trust_level] != current_user.hackatime_trust_level
    stats[:totals]
  rescue OauthClient::Error, SocketError, SystemCallError, Timeout::Error => error
    Rails.logger.warn("Hackatime fetch failed: #{error.message}")
    @hackatime_failed = true
    flash.now[:alert] = "Couldn't reach Hackatime just now. Hours may be out of date."
    nil
  end

  def apply_hackatime(project, totals)
    project.apply_totals(totals, ai: fetch_ai(project))
    days = fetch_days(project)
    project.work_days = days if days
  end

  # Seconds worked per day, or nil if Hackatime can't say. Only for the streak, so nobody is bothered about it.
  def fetch_days(project)
    return {} if project.hackatime_projects.empty?
    return nil if @hackatime_failed || !current_user.hackatime_connected?
    Providers.hackatime_days(current_user, project.hackatime_projects, zone: their_zone)
  rescue OauthClient::Error => error
    Rails.logger.warn("Hackatime days failed: #{error.message}")
    nil
  end

  # Seconds of AI coding in a project, or nil if Hackatime can't say.
  def fetch_ai(project)
    return nil if @hackatime_failed || !current_user.hackatime_connected?
    Providers.hackatime_ai_seconds(current_user, project.hackatime_projects)
  rescue OauthClient::Error => error
    Rails.logger.warn("Hackatime AI time failed: #{error.message}")
    nil
  end

  def sync_projects(projects)
    totals = fetch_stats or return false
    projects.reject(&:shipped?).each do |project|
      before = progress(project)
      apply_hackatime(project, totals)
      capture_progress(project, **before) if project.changed? && project.save
    end
    true
  end

  def progress(project) = { seconds: project.seconds, ready: project.ready? }

  # The two moments between making a project and shipping it: they've really started, and they have their hours.
  # We only find out when they open a page here, so these can be late.
  def capture_progress(project, seconds:, ready:)
    details = { project_id: project.id, plan: project.plan }
    capture_event("coding_started", details) if seconds < STARTED && project.seconds >= STARTED
    capture_event("hours_reached", details.merge(hours: project.hours)) if !ready && project.ready?
  end
end
