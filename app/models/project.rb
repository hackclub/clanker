class Project < ApplicationRecord
  SCREENSHOT_TYPES = %w[image/png image/jpeg image/webp].freeze
  SCREENSHOT_MAX = 5.megabytes
  LINK = /\Ahttps?:\/\/\S+\z/i

  belongs_to :user
  has_one_attached :screenshot

  # The Hackatime projects whose time counts toward this one. Their hours are added up.
  normalizes :hackatime_projects, with: ->(names) { Array(names).map(&:to_s).compact_blank.uniq }
  validate :hackatime_projects_not_reused
  belongs_to :reviewed_by, class_name: "User", optional: true

  # Review states, in order: waiting (shipped, nobody has looked), approved, fulfilled (plan paid for).
  # Sending a project back un-ships it so the person can fix it and ship again.
  scope :waiting, -> { where.not(shipped_at: nil).where(approved_at: nil) }
  scope :approved, -> { where.not(approved_at: nil).where(fulfilled_at: nil) }
  scope :fulfilled, -> { where.not(fulfilled_at: nil) }

  has_many :ari_deliveries, dependent: :delete_all

  # The ID Ari knows this project by.
  def ari_external_id = "clanker-#{id}"
  def self.find_by_ari_external_id(external_id) = find_by(id: external_id.to_s[/\Aclanker-(\d{1,18})\z/, 1])

  def approved? = approved_at.present?
  def fulfilled? = fulfilled_at.present?

  validates :name, presence: true, length: { maximum: 80 }
  validates :repo_url, presence: true, format: { with: LINK, message: "must be a link starting with http:// or https://" }
  validates :playable_url, format: { with: LINK, message: "must be a link starting with http:// or https://" }, allow_blank: true
  validates :plan, inclusion: { in: Plan.keys, message: "must be one of the listed plans" }
  validate :screenshot_is_a_still_image

  # Needed before a project can ship.
  with_options on: :ship do
    validates :playable_url, :description, presence: true
    validate { errors.add(:screenshot, "is required") unless screenshot.attached? }
  end

  # Hack Club's standard feedback (NPS) questions, asked right after a project ships.
  with_options on: :feedback do
    validates :heard_from, presence: true
    validates :nps_score, inclusion: { in: 0..10, message: "needs a number from 0 to 10" }
  end

  def feedback_given? = nps_score.present?

  def plan_info = Plan.find(plan)
  def hours_needed = plan_info.hours

  def seconds = tracked_seconds.to_i
  def hours = (seconds / 3600.0).floor(1)
  # The hours that count for the record: what Ari's reviewer settled on, or else what was tracked.
  def credited_hours = approved_seconds ? (approved_seconds / 3600.0).floor(1) : hours
  def approved_short? = approved_seconds.present? && approved_seconds < hours_needed * 3600
  def percent = [ (seconds * 100.0 / (hours_needed * 3600)).floor, 100 ].min
  def ready? = hackatime_projects.any? && seconds >= hours_needed * 3600
  def shipped? = shipped_at.present?

  # totals: { "hackatime project name" => seconds logged since the program started }
  def apply_totals(totals)
    return if hackatime_projects.empty?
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

  def screenshot_is_a_still_image
    return unless screenshot.attached?
    errors.add(:screenshot, "must be a PNG, JPEG or WebP image (no GIFs or videos)") unless SCREENSHOT_TYPES.include?(screenshot.blob.content_type)
    errors.add(:screenshot, "must be 5 MB or smaller") if screenshot.blob.byte_size > SCREENSHOT_MAX
  end
end
