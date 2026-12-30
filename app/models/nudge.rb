# What the home page tells someone who's logged in: where they are, and the one thing to do next.
# Only uses what's saved, so the home page never waits on Hackatime.
Nudge = Data.define(:title, :text, :button, :percent) do
  def todo? = button != "Your projects"

  # today: the date where they are.
  def self.for(user, today:)
    projects = user.projects.includes(:submissions).order(created_at: :desc).to_a
    guide = Onboarding.for(user, projects)
    nudge = guide ? for_step(guide) : for_projects(projects)
    # Only when they have hours to do. What's saved can be old, so this never says a streak is about to end.
    streak = Streak.new(projects, today: today).length
    nudge.percent.to_i.between?(1, 99) && streak > 1 ? nudge.with(text: "#{nudge.text} You're on a #{streak}-day streak!") : nudge
  end

  def self.for_step(guide)
    project = guide.project
    title = "Step #{guide.number} of #{Onboarding::STEPS.size}: #{guide.title(guide.current).downcase_first}"
    case guide.current
    when :name then new(title, "Pick a name and an AI to get going.", "Get started", nil)
    when :hackatime then new(title, "Set it up so your time on #{project.name} counts.", "Carry on", nil)
    when :code then new(title, "Write some code for #{project.name}, then check that it's being tracked.", "Carry on", nil)
    when :hours then building(project, title)
    when :ship then ready(project, "You did your #{project.hours_needed} hours!")
    end
  end

  # Past the guide. The project that needs them most comes first.
  def self.for_projects(projects)
    open = projects.reject { |project| project.shipped? || project.rejected_for_good? || project.too_late? }
    if (project = open.find { |candidate| candidate.review_note.present? })
      new("#{project.name} needs a fix", "Your reviewer left a note. Fix it and ship again.", "See the note", nil)
    elsif (project = open.find(&:ready?))
      ready(project, "#{project.name} has its #{project.hours_needed} hours")
    elsif (project = open.max_by(&:percent))
      building(project, "Keep going on #{project.name}")
    elsif (project = projects.find { |candidate| candidate.shipped? && !candidate.fulfilled? })
      new("#{project.name} is being reviewed", "Nothing to do right now. You'll see the result on your projects page.", "Your projects", nil)
    else
      new("Your projects", "See how they're doing.", "Your projects", nil)
    end
  end

  def self.ready(project, title)
    new(title, "Happy with #{project.name}? Ship it, and once it passes review we'll pay for your #{project.plan_info.name}.", "Ship it", 100)
  end

  def self.building(project, title)
    left = (project.hours_needed - project.hours).round(1)
    new(title, "You're #{project.hours} hours into #{project.name}, with #{left} to go.", "Carry on", project.percent)
  end
end
