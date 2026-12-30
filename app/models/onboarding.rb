# Walks someone through their first project on /projects, one step at a time. It goes away once they've
# shipped or made a second project: then they know how it works, and see plain project cards instead.
class Onboarding
  STEPS = %i[name hackatime code hours ship].freeze

  attr_reader :user, :project

  def self.for(user, projects)
    return if Clanker.closed? || projects.size > 1
    project = projects.first
    new(user, project) unless project && (project.shipped? || project.submissions.any?)
  end

  def initialize(user, project)
    @user, @project = user, project
  end

  # Steps can be done out of order: plenty of people link Hackatime before they have a project.
  def done?(step)
    case step
    when :name then project.present?
    when :hackatime then user.hackatime_connected?
    when :code then project.present? && project.hackatime_projects.any?
    when :hours then project.present? && project.ready?
    when :ship then false
    end
  end

  def current = STEPS.find { |step| !done?(step) }
  # Has a project, but can't go on without a code editor.
  def needs_computer? = %i[hackatime code].include?(current)
  def number(step = current) = STEPS.index(step) + 1

  def title(step)
    case step
    when :name then "Pick something you'll be proud of"
    when :hackatime then "Set up Hackatime"
    when :code then "Start coding"
    when :hours then "Build for #{project&.hours_needed || Plan.all.first.hours} hours"
    when :ship then "Ship it"
    end
  end
end
