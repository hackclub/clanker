class User < ApplicationRecord
  ADDRESS_FIELDS = %i[address_line1 address_line2 city state postal_code country].freeze

  DEV_HCA_ID = "dev" # the made-up account /dev_login creates in development

  has_many :projects, dependent: :destroy
  has_many :mcp_grants, dependent: :delete_all

  # Reviewers can review projects. Admins can too, and also see addresses, do the final check and manage people.
  def can_review? = admin? || reviewer?

  def dev? = Rails.env.development? && hca_id == DEV_HCA_ID

  # PostHog distinct id: the primary key, not the email or name (those change and are PII).
  # posthog-rails reads this to attach the signed-in user to captured exceptions.
  def posthog_distinct_id = id.to_s

  # Person properties sent with identify (PII belongs on the person, never on events).
  def posthog_properties
    { email: email, name: name, admin: admin? }.compact
  end

  # Optional "get to know you" questions, from Hack Club's welcome survey. Answers live in welcome_survey.
  WELCOME_QUESTIONS = {
    "first_program" => "Which Hack Club program did you sign up for when you joined Hack Club?",
    "goals" => "What are your personal goals in the next 2-3 years? If everything goes perfectly, how are you a different person by then? What would you have accomplished?",
    "technical_journey" => "What types of technical projects have you made so far, if any, and what do you see as your next step? Where are you currently at on your technical journey?",
    "made_a_friend" => "Have you made a friend through Hack Club?",
    "program_ideas" => "What ideas do you have for future Hack Club programs? What would you love to exist?",
    "stuck" => "Are you currently stuck on something in Hack Club and need help? We'll look into it and try to get a staff member to help you!"
  }.freeze

  encrypts :hackatime_token, :hca_token
  encrypts :birthday, *ADDRESS_FIELDS

  # Needed before a project can ship (the fields Hack Club requires for every YSWS submission).
  # They all come from the person's Hack Club Auth account, never from a form here.
  validate :identity_complete, on: :ship

  # Copies what Hack Club Auth knows about the person (the "identity" from /api/v1/me).
  def apply_identity(identity)
    address = Array(identity["addresses"]).then { |list| list.find { |a| a["primary"] } || list.first } || {}
    assign_attributes(
      email: identity["primary_email"].presence || email,
      first_name: identity["first_name"], last_name: identity["last_name"],
      name: [ identity["first_name"], identity["last_name"] ].compact_blank.join(" ").presence || name,
      slack_id: identity["slack_id"].presence || slack_id,
      birthday: identity["birthday"],
      verification_status: identity["verification_status"], ysws_eligible: identity["ysws_eligible"],
      address_line1: address["line_1"], address_line2: address["line_2"], city: address["city"],
      state: address["state"], postal_code: address["postal_code"], country: address["country"]
    )
  end

  def address? = [ address_line1, city, postal_code, country ].all?(&:present?)
  def address_lines
    [ address_line1, address_line2, [ city, state, postal_code ].compact_blank.join(", "), country ].compact_blank
  end

  # Hack Club Auth's answer on whether this is a real teenager:
  # "verified", "pending" (being reviewed), "needs_submission" or "ineligible".
  def verified? = verification_status == "verified"

  def hackatime_connected? = hackatime_token.present?
  def hackatime_banned? = hackatime_trust_level == "red"
  def full_name = [ first_name, last_name ].compact_blank.join(" ").presence || name.presence || "(no name)"
  # What reviewers see. Never falls back to a full name or email.
  def public_name = first_name.presence || slack_id.presence || "Someone"
  def display_name = first_name.presence || name.presence || email.presence || "you"

  def birthdate
    Date.iso8601(birthday.to_s)
  rescue ArgumentError
    nil
  end

  def age(today = Date.current)
    return nil unless birthdate
    today.year - birthdate.year - (today.strftime("%m%d") < birthdate.strftime("%m%d") ? 1 : 0)
  end

  private

  def identity_complete
    errors.add(:base, "Hack Club hasn't verified your age yet") unless verified?
    errors.add(:base, "Your Hack Club account has no name on it") if first_name.blank? || last_name.blank?
    errors.add(:base, "Your Hack Club account has no mailing address on it") unless address?
    if birthdate.nil?
      errors.add(:base, "Your Hack Club account has no birthday on it")
    elsif age > Clanker::MAX_AGE
      errors.add(:base, "Hack Club programs are for people #{Clanker::MAX_AGE} and under")
    elsif age < Clanker::MIN_AGE
      errors.add(:base, "Clanker is for people #{Clanker::MIN_AGE} and older")
    end
  end
end
