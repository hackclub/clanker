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
    back.submissions.first.send_back!(by: @reviewer, feedback: "No README")

    assert_equal 2, AirtableMirror.sync
    assert_equal "Waiting", row(waiting)["Review Status"]
    assert_equal "Sent back", row(back.reload)["Review Status"]
    assert_equal "No README", row(back)["Feedback"]
    assert_nil row(draft)
    assert_equal 3, @rows.size, "the blank row is left alone"
  end

  test "only sends what changed, and clears what was emptied" do
    robot = project("Robot").tap(&:ship!)
    project("Boat").ship!
    AirtableMirror.sync
    assert_equal 0, AirtableMirror.sync
    assert_equal 1, @writes.size

    robot.update!(description: nil, nps_score: 9)
    assert_equal 1, AirtableMirror.sync
    assert_equal [ "Description", "NPS Score", "Project ID", "Project Updated At" ], @writes.last["records"].sole["fields"].keys.sort
    assert_not row(robot).key?("Description")
    assert_equal 9, row(robot)["NPS Score"]
  end

  test "columns have the latest ship, and the JSON has them all" do
    robot = project("Robot").tap(&:ship!)
    robot.submissions.first.send_back!(by: @reviewer, feedback: "No README")
    robot.reload.ship!
    AirtableMirror.sync

    assert_equal 2, row(robot)["Ship Count"]
    assert_equal "Waiting", row(robot)["Review Status"]
    assert_nil row(robot)["Feedback"]
    ships = JSON.parse(row(robot)["All Ships (JSON)"])
    assert_equal [ "rejected", "pending" ], ships.pluck("status")
    assert_equal [ "sent_back", "Rita / URITA" ], ships.first["events"].sole.values_at("action", "by")
  end

  test "personal details and tokens stay here" do
    project("Robot").ship!
    AirtableMirror.sync
    [ "maker@example.com", "2010-05-05", "Falls Road", "secret-token", "Maker Test" ].each { |secret| assert_not_includes @writes.to_json, secret }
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

  def project(name)
    @maker.projects.create!(name: name, description: "A #{name}", repo_url: "https://example.com/#{name}", playable_url: "https://example.com/play",
      plan: "claude_pro", hackatime_projects: [ name.downcase ], tracked_seconds: 4 * 3600, ai_seconds: 0)
  end

  def row(project) = @rows.find { |fields| fields["Project ID"] == project.id }
end
