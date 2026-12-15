class Project < ApplicationRecord
  SCREENSHOT_TYPES = %w[image/png image/jpeg image/webp].freeze
  SCREENSHOT_MAX = 5.megabytes
  LINK = /\Ahttps?:\/\/\S+\z/i

  belongs_to :user
  has_one_attached :screenshot
  belongs_to :reviewed_by, class_name: "User", optional: true

  # Review states, in order: waiting (shipped, nobody has looked), approved, fulfilled (plan paid for).
  # Sending a project back un-ships it so the person can fix it and ship again.
  scope :waiting, -> { where.not(shipped_at: nil).where(approved_at: nil) }
  scope :approved, -> { where.not(approved_at: nil).where(fulfilled_at: nil) }
  scope :fulfilled, -> { where.not(fulfilled_at: nil) }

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

  def plan_info = Plan.find(plan)
  def hours_needed = plan_info.hours

  def seconds = tracked_seconds.to_i
  def hours = (seconds / 3600.0).floor(1)
  def percent = [ (seconds * 100.0 / (hours_needed * 3600)).floor, 100 ].min
  def ready? = hackatime_project.present? && seconds >= hours_needed * 3600
  def shipped? = shipped_at.present?

  # totals: { "hackatime project name" => seconds logged since the program started }
  def apply_totals(totals)
    return if hackatime_project.blank?
    self.tracked_seconds = totals.fetch(hackatime_project, 0)
    self.synced_at = Time.current
  end

  private

  def screenshot_is_a_still_image
    return unless screenshot.attached?
    errors.add(:screenshot, "must be a PNG, JPEG or WebP image (no GIFs or videos)") unless SCREENSHOT_TYPES.include?(screenshot.blob.content_type)
    errors.add(:screenshot, "must be 5 MB or smaller") if screenshot.blob.byte_size > SCREENSHOT_MAX
  end
end
