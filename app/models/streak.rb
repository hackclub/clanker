# How many days someone has kept building. A day counts from 20 minutes of work on any of their projects.
# Missing one day is fine, missing two in a row ends it. Just for fun: nothing is paid for it.
class Streak
  MINIMUM = 20.minutes.to_i
  Day = Data.define(:date, :worked)

  # today: the date where they are.
  def initialize(projects, today:)
    @today = today
    seconds = projects.map(&:work_days).reduce({}) { |all, days| all.merge(days) { |_, a, b| a + b } }
    @worked = seconds.select { |_, worked| worked >= MINIMUM }.keys.map { |date| Date.iso8601(date) }.select { |date| date <= today }.to_set
  end

  # Days worked, without the missed ones in between.
  def length
    @length ||= begin
      day, count = @worked.max, 0
      if day && day >= @today - 2
        while @worked.include?(day) || @worked.include?(day - 1)
          count += 1 if @worked.include?(day)
          day -= 1
        end
      end
      count
    end
  end

  def today? = @worked.include?(@today)
  # Yesterday was missed, so it's over if today is too.
  def ends_today? = length.positive? && @worked.max == @today - 2

  # The last week, oldest first.
  def week = (@today - 6..@today).map { |date| Day.new(date, @worked.include?(date)) }

  def title = length.zero? ? "Start a streak" : "#{length}-day streak#{"!" if today?}"

  def text
    minutes = MINIMUM / 60
    if length.zero? then "Build for #{minutes} minutes today and it's day 1."
    elsif today? then "Today counts. Come back tomorrow to make it #{length + 1}."
    elsif ends_today? then "It ends today, but #{minutes} minutes of building saves it."
    else "Build for #{minutes} minutes today to make it #{length + 1}."
    end
  end
end
