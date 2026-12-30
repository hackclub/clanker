require "test_helper"

class AirtableMirrorTest < ActiveSupport::TestCase
  REAL_PERFORM = AirtableMirror.method(:perform)

  # A stand-in for Airtable: keeps rows, gives them back two at a time, and leaves out empty fields like the real one.
  setup do
    ENV["AIRTABLE_API_KEY"] = "test"
    @rows = rows = [ {} ] # a blank row, like the ones a new table starts with
    @writes = writes = []
    @answer = answer = { code: "200" }
    AirtableMirror.define_singleton_method(:perform) do |uri, request|
      next Net::HTTPUnprocessableEntity.new("1.1", "422", "").tap { |r| r.define_singleton_method(:body) { '{"error":"nope"}' } } if answer[:code] == "422"
      if request.is_a?(Net::HTTP::Get)
        from = Rack::Utils.parse_query(uri.query)["offset"].to_i
        body = { records: rows[from, 2].map { |fields| { id: "rec", fields: fields } }, offset: (from + 2).to_s.then { |o| o if rows.size > from + 2 } }.compact
      else
        sent = JSON.parse(request.body)
        writes << sent
        sent["records"].each do |record|
          row = rows.find { |r| r["Project ID"] == record["fields"]["Project ID"] } || {}.tap { |r| rows << r }
          row.merge!(record["fields"]).compact_blank!
        end
        body = {}
      end
      Net::HTTPOK.new("1.1", "200", "OK").tap { |r| r.define_singleton_method(:body) { body.to_json } }
    end
    @maker = person("maker", slack_id: "UMAKER", email: "maker@example.com", birthday: "2010-05-05", address_line1: "15 Falls Road", hackatime_token: "secret-token")
    @reviewer = person("rita", reviewer: true, slack_id: "URITA")
  end

  teardown do
    AirtableMirror.define_singleton_method(:perform, REAL_PERFORM)
    ENV.delete("AIRTABLE_API_KEY")
  end

  test "every project that was ever shipped gets one row, and drafts don't" do
    waiting, back = project("Robot").tap(&:ship!), project("Boat").tap(&:ship!)
    draft = project("Draft")
    record(back.submissions.first)
    back.submissions.first.send_back!(by: @reviewer, feedback: "No README")

    assert_equal 2, AirtableMirror.sync
    assert row(waiting)
    assert row(back)
    assert_nil row(draft)
    assert_equal 3, @rows.size, "the blank row is left alone"
  end

  test "has the maker's details, but the hours only after the final check" do
    robot = project("Robot").tap(&:ship!)
    ship = robot.submissions.first
    AirtableMirror.sync
    assert_equal [ "Maker", "Test", "maker@example.com", "15 Falls Road", "2010-05-05", "octocat" ],
      row(robot).values_at("First Name", "Last Name", "Email", "Address (Line 1)", "Birthday", "GitHub Username")
    assert_equal "https://clanker.hackclub.com/admin/submissions/#{ship.id}", row(robot)["Admin Project Link"]
    decision = [ "Optional - Override Hours Spent", "Optional - Override Hours Spent Justification", "Approved At", "Reviewed By" ]
    assert_empty row(robot).keys & decision

    ship.update!(status: "approved", approved_hours: 3.5, reviewed_by: @reviewer, reviewed_at: Time.utc(2026, 12, 20), analysis: "Works well")
    assert_equal 0, AirtableMirror.sync, "Telescreen can still find something"

    ada = person("ada", admin: true)
    ship.update!(paid_at: Time.current, paid_by: ada)
    assert_equal 1, AirtableMirror.sync
    assert_equal decision.sort, (@writes.last["records"].sole["fields"].keys - [ "Project ID" ]).sort
    assert_equal [ 3.5, "2026-12-20", "Rita Test" ], row(robot).values_at("Optional - Override Hours Spent", "Approved At", "Reviewed By")
    assert_includes row(robot)["Optional - Override Hours Spent Justification"], "Works well"
    assert_equal 0, AirtableMirror.sync

    ship.update!(paid_at: nil)
    record(ship)
    ship.reload.send_back!(by: ada, feedback: "Broken")
    AirtableMirror.sync
    assert_empty row(robot).keys & decision
  end

  test "only sends what changed, and clears what was emptied" do
    robot = project("Robot").tap(&:ship!)
    robot.update!(heard_from: "Slack")
    project("Boat").ship!
    AirtableMirror.sync
    assert_equal 0, AirtableMirror.sync
    assert_equal 1, @writes.size

    robot.update!(heard_from: nil, improve: "More plans")
    assert_equal 1, AirtableMirror.sync
    assert_equal [ "How can we improve?", "How did you hear about this?", "Project ID" ], @writes.last["records"].sole["fields"].keys.sort
    assert_not row(robot).key?("How did you hear about this?")
  end

  test "shipping again updates the same row" do
    robot = project("Robot").tap(&:ship!)
    AirtableMirror.sync
    record(robot.submissions.first)
    robot.submissions.first.send_back!(by: @reviewer, feedback: "No README")
    robot.reload.update!(description: "Better")
    robot.ship!
    AirtableMirror.sync
    assert_equal 2, @rows.size
    assert_equal "Better", row(robot)["Description"]
  end

  test "tokens stay here" do
    project("Robot").ship!
    AirtableMirror.sync
    assert_not_includes @writes.to_json, "secret-token"
  end

  test "sends more than ten rows in batches" do
    12.times { |i| project("Robot#{i}").ship! }
    assert_equal 12, AirtableMirror.sync
    assert_equal [ 10, 2 ], @writes.map { |write| write["records"].size }
  end

  test "a new screenshot is sent once" do
    robot = project("Robot").tap(&:ship!)
    robot.screenshot.attach(io: StringIO.new("png"), filename: "me.png", content_type: "image/png")
    ActiveStorage::Blob.update_all(service_name: "r2")
    name = "screenshot-#{robot.screenshot.blob.id}.png"
    fake_r2 = Object.new.tap { |r2| r2.define_singleton_method(:url) { |*, **| "https://r2.example.com/me.png" } }
    services = ActiveStorage::Blob.services
    ActiveStorage::Blob.services = { "r2" => fake_r2 }.tap { |list| list.define_singleton_method(:fetch) { |key, &_| self[key.to_s] } }

    AirtableMirror.sync
    assert_equal [ { "url" => "https://r2.example.com/me.png", "filename" => name } ], row(robot)["Screenshot"]
    row(robot)["Screenshot"] = [ { "id" => "att1", "url" => "https://airtable.example.com/x", "filename" => name } ]
    assert_equal 0, AirtableMirror.sync
  ensure
    ActiveStorage::Blob.services = services if services
  end

  test "a refusal from Airtable is an error, not silence" do
    @answer[:code] = "422"
    assert_raises(AirtableMirror::Error) { AirtableMirror.sync }
  end

  test "doesn't run by itself outside production" do
    assert_nil AirtableMirror.start
  end

  private

  def person(name, **attributes) = User.create!(hca_id: name, first_name: name.capitalize, last_name: "Test", **attributes)
  def record(ship) = ship.recording.attach(io: StringIO.new("\x1A\x45\xDF\xA3".b), filename: "review.webm", content_type: "video/webm")

  def project(name)
    @maker.projects.create!(name: name, description: "A #{name}", repo_url: "https://github.com/octocat/#{name}", playable_url: "https://example.com/play",
      plan: "claude_pro", hackatime_projects: [ name.downcase ], tracked_seconds: 4 * 3600, ai_seconds: 0)
  end

  def row(project) = @rows.find { |fields| fields["Project ID"] == project.id }
end
