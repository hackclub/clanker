class Project < ApplicationRecord
  SCREENSHOT_TYPES = %w[image/png image/jpeg image/webp].freeze
  SCREENSHOT_MAX = 5.megabytes
  LINK = /\Ahttps?:\/\/\S+\z/i

  belongs_to :user
  has_many :submissions, dependent: :destroy
  has_one_attached :screenshot

  # The Hackatime projects whose time counts toward this one. Their hours are added up.
  normalizes :hackatime_projects, with: ->(names) { Array(names).map(&:to_s).compact_blank.uniq }
  validate :hackatime_projects_not_reused
  belongs_to :reviewed_by, class_name: "User", optional: true

  # Where it is right now: shipped (waiting), approved, fulfilled (plan paid for). Each ship is also a
  # Submission, which is what reviewers work with and what keeps these up to date. Sending a project
  # back un-ships it so the person can fix it and ship again.
  def approved? = approved_at.present?
  def fulfilled? = fulfilled_at.present?
  def rejected_for_good? = rejected_for_good_at.present?

  # Hosts the submission guidelines don't allow: they fall asleep, or aren't something you can just try.
  BLOCKED_HOSTS = { "streamlit.app" => "Streamlit", "onrender.com" => "Render", "colab.research.google.com" => "Colab notebook",
    "scratch.mit.edu" => "Scratch", "drive.google.com" => "Google Drive" }.freeze

  # Marks it shipped and puts a snapshot of it in the review queue.
  def ship!
    transaction do
      update!(shipped_at: Time.current)
      submissions.create!(attributes.slice("name", "description", "repo_url", "playable_url", "plan", "hackatime_projects", "ai_seconds")
        .merge(tracked_seconds: seconds))
    end
  end

  validates :name, presence: true, length: { maximum: 80 }
  # Optional until shipping: most people make their project here before they have a repo.
  validates :repo_url, format: { with: LINK, message: "must be a link starting with http:// or https://" }, allow_blank: true
  validates :playable_url, format: { with: LINK, message: "must be a link starting with http:// or https://" }, allow_blank: true
  validates :plan, inclusion: { in: Plan.keys, message: "must be one of the listed plans" }
  validates :kind, inclusion: { in: ProjectKind.keys, message: "must be one of the listed kinds" }, allow_blank: true
  validate :screenshot_is_a_still_image

  # Needed before a project can ship.
  with_options on: :ship do
    validates :repo_url, :playable_url, :description, presence: true
    validates :kind, presence: { message: "needs a pick, so we know what to look for" }
    validate { errors.add(:screenshot, "is required") unless screenshot.attached? }
    validate :playable_host_allowed
  end

  # Hack Club's standard feedback (NPS) questions, asked right after a project ships.
  with_options on: :feedback do
    validates :heard_from, presence: true
    validates :nps_score, inclusion: { in: 0..10, message: "needs a number from 0 to 10" }
  end

  def feedback_given? = nps_score.present?

  def plan_info = Plan.find(plan)
  def kind_info = ProjectKind.find(kind)
  def hours_needed = hours_needed_for(plan_info)

  # $20 plans used to cost 3 hours. Projects that shipped back then keep that.
  def hours_needed_for(plan) = three_hour_deal? && plan.price <= 20 ? 3 : plan.hours

  def seconds = tracked_seconds.to_i
  def counted_seconds = Clanker.counted_seconds(seconds, [ ai_seconds.to_i, seconds ].min)
  # What the plan is judged by. Projects shipped before AI coding counted for a third keep all their hours.
  def plan_seconds = plan_by_tracked_hours? ? seconds : counted_seconds
  def hours = (plan_seconds / 3600.0).floor(1)
  # Rounded up to a whole minute, so it never says 0m to go too early.
  def seconds_left = [ ((hours_needed * 3600 - plan_seconds) / 60.0).ceil * 60, 0 ].max
  def percent = [ (plan_seconds * 100.0 / (hours_needed * 3600)).floor, 100 ].min
  def ready? = hackatime_projects.any? && plan_seconds >= hours_needed * 3600
  def shipped? = shipped_at.present?
  def sent_back? = !shipped? && !rejected_for_good? && review_note.present?
  # Made with the "I'm still deciding" button.
  UNDECIDED = "My first project"
  def undecided? = name == UNDECIDED
  # After the deadline nothing new can ship, but a project that was sent back can still be fixed and shipped again.
  def too_late? = Clanker.closed? && !shipped? && review_note.blank? && submissions.empty?

  # totals: { "hackatime project name" => seconds logged since the program started }
  # ai: how many of those seconds were AI coding, or nil if we couldn't find out (reviewing asks again)
  def apply_totals(totals, ai: nil)
    return if hackatime_projects.empty?
    self.ai_seconds = ai
    self.tracked_seconds = hackatime_projects.sum { |name| totals.fetch(name, 0) }
    self.synced_at = Time.current
  end

  private

  # Each Hackatime project can count toward only one project, or the same hours would be paid for twice.
  def hackatime_projects_not_reused
    return if user.nil? || hackatime_projects.empty?
    taken = user.projects.where.not(id: id).pluck(:hackatime_projects).flatten & hackatime_projects
    errors.add(:base, "#{taken.to_sentence} already #{taken.one? ? "counts" : "count"} toward another of your projects") if taken.any?
  end

  def playable_host_allowed
    uri = URI.parse(playable_url.to_s)
    host = uri.host.to_s.downcase
    name = BLOCKED_HOSTS.find { |blocked, _| host == blocked || host.end_with?(".#{blocked}") }&.last
    errors.add(:playable_url, "can't be a #{name} link. Hack Club doesn't accept those, so put it somewhere else, like Vercel, Railway or Nest") if name
    problem = kind_info&.problem_with(uri)
    errors.add(:playable_url, problem) if problem
  rescue URI::InvalidURIError
    errors.add(:playable_url, "isn't a link we can read")
  end

  def screenshot_is_a_still_image
    return unless screenshot.attached?
    errors.add(:screenshot, "must be a PNG, JPEG or WebP image (no GIFs or videos)") unless SCREENSHOT_TYPES.include?(screenshot.blob.content_type)
    errors.add(:screenshot, "must be 5 MB or smaller") if screenshot.blob.byte_size > SCREENSHOT_MAX
  end
end
