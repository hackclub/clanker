require "test_helper"

class TelescreenTest < ActionDispatch::IntegrationTest
  REAL_PERFORM = Telescreen.method(:perform)
  REAL_ENTRIES = Ships.method(:entries)
  REAL_CURRENT_USER = ApplicationController.instance_method(:current_user)

  # A stand-in for Telescreen: keeps projects by ID, and gives back the same one for the same external ID.
  setup do
    ENV["TELESCREEN_API_KEY"] = "test"
    @there = there = {}
    @posts = posts = []
    @refuse = refuse = {}
    Telescreen.define_singleton_method(:perform) do |uri, request|
      answer = ->(code, body) { Net::HTTPResponse::CODE_TO_OBJ[code.to_s].new("1.1", code.to_s, "").tap { |r| r.define_singleton_method(:body) { body.to_json } } }
      raise "wrong headers" unless request["Authorization"] == "Bearer test" && request["Robert-Version"]
      id = uri.path[%r{/projects/([^/]+)}, 1]
      body = JSON.parse(request.body) if request.body
      if refuse[:code]
        next answer.(refuse[:code], { message: "No thanks" })
      elsif uri.path.end_with?("/projects")
        posts << body
        found = there.values.find { |project| project["externalId"] == body["externalId"] }
        found ||= there["t#{there.size + 1}"] = { "id" => "t#{there.size + 1}", "externalId" => body["externalId"], "state" => "awaiting_review", "review" => nil, "outcome" => nil }
        answer.(200, { id: found["id"] })
      elsif there[id].nil?
        answer.(404, { message: "Not found" })
      elsif uri.path.end_with?("/outcome")
        posts << body
        there[id].merge!("state" => "decided", "outcome" => body)
        answer.(200, { outcome: body })
      else
        answer.(200, { project: there[id] })
      end
    end
    Ships.define_singleton_method(:entries) { [] }
    @maker = person("maker", slack_id: "UMAKER", hackatime_uid: "42", email: "maker@example.com", address_line1: "15 Falls Road")
    @reviewer = person("rita", reviewer: true)
    @admin = person("ada", admin: true)
    @project = @maker.projects.create!(name: "Robot", description: "A robot", repo_url: "https://example.com/robot", playable_url: "https://example.com/play",
      plan: "claude_pro", hackatime_projects: [ "robot" ], tracked_seconds: 6 * 3600, ai_seconds: 0).tap(&:ship!)
    @ship = @project.submissions.first
  end

  teardown do
    Telescreen.define_singleton_method(:perform, REAL_PERFORM)
    Ships.define_singleton_method(:entries, REAL_ENTRIES)
    ApplicationController.define_method(:current_user, REAL_CURRENT_USER)
    ENV.delete("TELESCREEN_API_KEY")
  end

  test "only approved projects are sent, once, without personal details" do
    Telescreen.sync
    assert_empty @posts
    approve
    2.times { Telescreen.sync }
    sent = @posts.sole
    assert_equal({ "slackId" => "UMAKER", "hackatimeId" => "42" }, sent["submitter"])
    assert_equal [ "robot" ], sent["hackatimeProjects"]
    assert_equal({ "start" => "2026-12-14T00:00:00Z", "end" => @ship.created_at.utc.iso8601 }, sent["window"])
    [ "maker@example.com", "Falls Road" ].each { |secret| assert_not_includes sent.to_json, secret }
    assert_equal "t1", @ship.reload.telescreen_id
  end

  test "can't be paid until there's a pass, and then Telescreen hears about it" do
    approve
    Telescreen.sync
    as @admin
    get path
    assert_includes response.body, "Waiting for Telescreen"
    assert_select "input[value='Mark as paid'][disabled]"
    pay
    assert_response :unprocessable_entity

    review("pass", note: "looks fine")
    Telescreen.sync
    get path
    assert_includes response.body, "looks fine"
    assert_select "input[value='Mark as paid'][disabled]", 0
    pay
    assert @ship.reload.paid?
    assert_includes @ship.full_justification, "Passed fraud review by Hack Club's Fraud Squad"
    assert_not_includes @ship.full_justification, "looks fine"
    Telescreen.sync
    assert_equal({ "status" => "approved" }, @posts.last)
    assert_no_difference(-> { @posts.size }) { Telescreen.sync }
  end

  test "a deduction comes off the hours without needing another reason" do
    approve
    Telescreen.sync
    review("pass_with_deduction", fields: { "deflateHours" => "1.5" })
    Telescreen.sync
    as @admin
    get path
    assert_select "input[name=approved_hours][value='4.5']"
    pay(hours: "6")
    assert_response :unprocessable_entity, "changing it back needs a note"
    pay(hours: "4.5")
    assert_equal 4.5, @ship.reload.approved_hours
    [ "approved for 4.5 hours", "took off 1.5 hours", "Deflated from 6h to 4.5h" ].each { |part| assert_includes @ship.full_justification, part }
  end

  test "odd deductions take nothing off" do
    approve
    Telescreen.sync
    [ nil, "", "lots", -2, "NaN", true ].each do |value|
      review("pass", fields: { "deflateHours" => value })
      Telescreen.sync
      assert_equal 6, @ship.reload.payable_hours, value.inspect
    end
  end

  test "fraud can't be paid, and the maker sees the same as anyone in fraud review" do
    approve
    Telescreen.sync
    as @maker
    get "/projects"
    waiting = css_select(".project").to_s
    review("fraud")
    Telescreen.sync
    assert_nil @ship.reload.telescreen_result, "not final yet"
    review("fraud", state: "decided")
    Telescreen.sync
    as @admin
    get path
    assert_includes response.body, "Telescreen found fraud"
    pay
    assert_response :unprocessable_entity
    ENV.delete("TELESCREEN_API_KEY")
    pay
    assert_response :unprocessable_entity
    as @maker
    get "/projects"
    assert_includes response.body, "passed its ship review!"
    assert_equal waiting, css_select(".project").to_s
    assert_not_includes response.body, "Telescreen"
  end

  test "reviewers don't see the Fraud Squad's note" do
    approve
    Telescreen.sync
    review("pass", note: "secret method")
    Telescreen.sync
    as @reviewer
    get path
    assert_response :success
    assert_not_includes response.body, "secret method"
  end

  test "couldn't review is up to the admin, with a warning" do
    approve
    Telescreen.sync
    review("could_not_review")
    Telescreen.sync
    as @admin
    get path
    assert_includes response.body, "Telescreen couldn't review this"
    pay
    assert @ship.reload.paid?
    assert_not_includes @ship.full_justification, "Passed fraud review"
  end

  test "a pass from Telescreen doesn't replace our own fraud check" do
    approve
    @ship.update!(fraud_checked_at: nil, fraud_checked_by: nil)
    Telescreen.sync
    review("pass")
    Telescreen.sync
    as @admin
    pay
    assert_response :unprocessable_entity
    assert_not @ship.reload.paid?
    post "#{path}/clear_fraud"
    pay
    assert @ship.reload.paid?
  end

  test "a pass that's taken back stops the payment" do
    approve
    Telescreen.sync
    review("pass")
    Telescreen.sync
    @there["t1"].merge!("state" => "pending_rejection")
    Telescreen.sync
    assert @ship.reload.telescreen_waiting?
    assert_raises(Submission::Refused) { @ship.pay!(by: @admin, hours: 6, note: "", justification: "") }
    assert_equal %w[approved fraud_cleared telescreen_sent telescreen_result telescreen_reopened], @ship.events.order(:id).pluck(:action)

    # Neither may a pass stay once it's something else that isn't final, or that we don't know.
    [ [ "fraud", "awaiting_review" ], [ "maybe", "decided" ], [ "pass", "withdrawn" ] ].each do |result, state|
      review("pass")
      Telescreen.sync
      assert_equal "pass", @ship.reload.telescreen_result
      review(result, state: state)
      Telescreen.sync
      assert @ship.reload.telescreen_waiting?, "#{result}, #{state}"
    end
  end

  test "trouble with one project doesn't hold up the others" do
    approve
    first = @ship
    @ship = @maker.projects.create!(name: "Boat", description: "A boat", repo_url: "https://example.com/boat", playable_url: "https://example.com/play",
      plan: "claude_pro", hackatime_projects: [ "boat" ], tracked_seconds: 6 * 3600, ai_seconds: 0).tap(&:ship!).submissions.first
    approve
    Telescreen.sync
    review("pass")
    @there[first.reload.telescreen_id] = [ "not a project" ]
    Telescreen.sync
    assert_equal "pass", @ship.reload.telescreen_result
  end

  test "a reviewer can't find out in the queue that their own project is held for fraud" do
    approve
    Telescreen.sync
    review("fraud", state: "decided")
    Telescreen.sync
    @maker.update!(reviewer: true)
    as @maker
    get "/admin?tab=approved"
    assert_includes response.body, "Robot"
    assert_not_includes css_select(".queue").text, "raud" # the page itself has a Pending fraud tab
    assert_not_includes response.body, "Telescreen"
    get path
    assert_response :not_found
  end

  test "the CSV has the hours after the deduction, and falling under the plan needs a reason" do
    approve
    Telescreen.sync
    review("pass_with_deduction", fields: { "deflateHours" => 3 })
    Telescreen.sync
    as @admin
    get "/admin/submissions.csv?tab=approved"
    assert_equal "3.0", CSV.parse(response.body, headers: true).first["Override Hours Spent"]
    pay(hours: "3")
    assert_response :unprocessable_entity
    assert_not @ship.reload.paid?
  end

  test "results we don't know change nothing" do
    approve
    Telescreen.sync
    review("maybe")
    Telescreen.sync
    assert @ship.reload.telescreen_waiting?
    @there["t1"].merge!("state" => "withdrawn", "review" => nil)
    Telescreen.sync
    as @admin
    get path
    assert_includes response.body, "withdrawn"
  end

  test "sent back at the final check: Telescreen is told, and the next ship is checked anew" do
    approve
    Telescreen.sync
    review("pass")
    Telescreen.sync
    @ship.reload.send_back!(by: @admin, feedback: "Demo is down")
    Telescreen.sync
    assert_equal({ "status" => "rejected", "reason" => "Demo is down" }, @posts.last)
    @project.reload.ship!
    @ship = @project.submissions.order(:id).last
    approve
    Telescreen.sync
    assert_equal "t2", @ship.reload.telescreen_id
    assert_nil @ship.telescreen_result
  end

  test "a refusal is shown and retried after an hour, being down is retried right away" do
    approve
    @refuse[:code] = 400
    Telescreen.sync
    assert_equal "No thanks", @ship.reload.telescreen_error
    as @admin
    get path
    assert_includes response.body, "No thanks"
    @refuse.clear
    Telescreen.sync
    assert_nil @ship.reload.telescreen_id
    travel(61.minutes) { Telescreen.sync }
    assert_equal "t1", @ship.reload.telescreen_id
    assert_nil @ship.telescreen_error

    @refuse[:code] = 401
    assert_raises(Telescreen::Down) { Telescreen.sync }
    @refuse[:code] = 500
    Telescreen.sync
    assert_nil @ship.reload.telescreen_error
  end

  test "deleted there without a result: sent again" do
    approve
    Telescreen.sync
    @there.clear
    2.times { Telescreen.sync }
    assert_equal "t1", @ship.reload.telescreen_id
    assert_equal 2, @posts.size
  end

  test "off without a key, and never by itself outside production" do
    assert_nil Telescreen.start
    ENV.delete("TELESCREEN_API_KEY")
    approve
    assert_raises(Telescreen::Error) { Telescreen.sync }
    as @admin
    pay
    assert @ship.reload.paid?
  end

  private

  def person(name, **attributes) = User.create!(hca_id: name, first_name: name.capitalize, last_name: "Test", **attributes)
  def record(ship) = ship.recording.attach(io: StringIO.new("\x1A\x45\xDF\xA3".b), filename: "review.webm", content_type: "video/webm")

  def approve
    record(@ship)
    @ship.approve!(by: @reviewer, hours: 6, feedback: "Nice robot", analysis: "Works well", technical_features: "Line following with PID, Bluetooth remote")
    @ship.clear_fraud!(by: @admin) # our own check, so that only Telescreen is in the way of paying
  end

  def review(result, state: "awaiting_review", note: nil, fields: {})
    @there.values.last.merge!("state" => state, "review" => { "result" => result, "note" => note, "fields" => fields, "at" => "2026-12-28T12:00:00Z" })
  end

  def path = "/admin/submissions/#{@ship.id}"
  def pay(hours: "6") = post("#{path}/pay", params: { approved_hours: hours })

  def as(user)
    id = user.id
    ApplicationController.define_method(:current_user) { @current_user ||= User.find(id) }
  end
end
