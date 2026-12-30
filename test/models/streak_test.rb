require "test_helper"

class StreakTest < ActiveSupport::TestCase
  TODAY = Date.new(2026, 12, 30)

  test "counts days worked, and forgives one missed day at a time" do
    { [] => 0, [ 0 ] => 1, [ 1 ] => 1, [ 2 ] => 1, [ 3 ] => 0, [ 0, 1, 2 ] => 3, [ 0, 2, 4 ] => 3, [ 0, 3 ] => 1, [ 1, 2, 4, 7 ] => 3, [ -1 ] => 0 }.each do |days_ago, length|
      assert_equal length, streak(days_ago).length, days_ago.inspect
    end
  end

  test "says what today does for it" do
    assert_equal [ "Start a streak", "Build for 20 minutes today and it's day 1." ], words([])
    assert_equal [ "2-day streak!", "Today counts. Come back tomorrow to make it 3." ], words([ 0, 1 ])
    assert_equal [ "2-day streak", "Build for 20 minutes today to make it 3." ], words([ 1, 2 ])
    assert_equal [ "2-day streak", "It ends today, but 20 minutes of building saves it." ], words([ 2, 3 ])
  end

  test "time on several projects adds up to a day" do
    projects = [ 700, 500 ].map { |seconds| Project.new(work_days: { TODAY.iso8601 => seconds }) }
    assert_equal 1, Streak.new(projects, today: TODAY).length
    assert_equal 0, Streak.new(projects.first(1), today: TODAY).length
  end

  test "Hackatime's time is split into days where they are, at midnight" do
    start = Time.utc(2026, 12, 30, 4, 30).to_f # 23:30 on the 29th in New York
    answers = { "robot" => [ { "start_time" => start, "end_time" => start + 3600 } ], "a, b" => [ { "start_time" => start, "end_time" => start + 60 } ], "empty" => nil }
    client = Object.new
    client.define_singleton_method(:get) { |path, _| { "spans" => answers.fetch(Rack::Utils.parse_query(URI(path).query)["project"]) } }
    real = Providers.method(:hackatime)
    Providers.define_singleton_method(:hackatime) { client }
    days = ->(zone) { Providers.hackatime_days(User.new, answers.keys, zone: ActiveSupport::TimeZone[zone]) }
    assert_equal({ "2026-12-29" => 1860, "2026-12-30" => 1800 }, days.("America/New_York"))
    assert_equal({ "2026-12-30" => 3660 }, days.("UTC"))
  ensure
    Providers.define_singleton_method(:hackatime, real)
  end

  private

  def streak(days_ago) = Streak.new([ Project.new(work_days: days_ago.to_h { |ago| [ (TODAY - ago).iso8601, 1200 ] }) ], today: TODAY)
  def words(days_ago) = streak(days_ago).then { |streak| [ streak.title, streak.text ] }
end
