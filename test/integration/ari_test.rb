require "test_helper"

class AriTest < ActionDispatch::IntegrationTest
  SETTINGS = { program_id: "prog", signing_secret: "whsec_out", webhook_secret: "whsec_in" }.freeze

  setup do
    @user = User.create!(hca_id: "u1", email: "maker@example.com", name: "Maker", slack_id: "U1", hackatime_uid: "42")
    @project = @user.projects.new(name: "Robot", description: "A robot", repo_url: "https://example.com/r",
      playable_url: "https://example.com/p", plan: "claude_pro", hackatime_projects: [ "robot" ],
      tracked_seconds: 4 * 3600, shipped_at: 1.hour.ago, ari_id: "AR-1", ari_sent_at: 1.hour.ago)
    @project.screenshot.attach(io: StringIO.new("\x89PNG\r\n\x1a\n".b), filename: "s.png", content_type: "image/png")
    @project.save!
    @requests = []
    @answers = []
    requests, answers = @requests, @answers
    stub_ari(:settings) { SETTINGS }
    stub_ari(:sending?) { true }
    stub_ari(:perform) do |uri, request|
      requests << [ uri, request ]
      answer = answers.shift || raise("unexpected request to #{uri}")
      answer.is_a?(Exception) ? raise(answer) : answer
    end
  end

  teardown do
    @restore.each { |name, original| Ari.define_singleton_method(name, original) }
    ApplicationController.define_method(:current_user, @real_current_user) if @real_current_user
  end

  test "refuses forged, stale and unsigned deliveries" do
    deliver "review.approved", secret: "wrong"
    assert_response :unauthorized
    deliver "review.approved", at: 6.minutes.ago
    assert_response :unauthorized
    post "/webhooks/ari", params: "{}", headers: { "Content-Type" => "application/json" }
    assert_response :unauthorized
    assert_not @project.reload.approved?
  end

  test "approval is saved once, and a retry changes nothing" do
    deliver "review.approved", review: { approved_seconds: 9000, note_to_maker: "Nice", audit_note: "ok" }
    assert_response :no_content
    @project.reload
    assert @project.approved?
    assert_equal 2.5, @project.credited_hours
    assert @project.approved_short?

    @project.update!(approved_at: nil)
    deliver "review.approved"
    assert_response :no_content
    assert_not @project.reload.approved?
    assert_equal 1, AriDelivery.count
  end

  test "changes, rejected and reverted un-ship with a note" do
    %w[review.changes review.rejected review.reverted].each_with_index do |event, i|
      @project.update!(shipped_at: Time.current, approved_at: Time.current)
      deliver event, id: "d#{i}", review: { note_to_maker: "Fix #{i}" }
      @project.reload
      assert_not @project.shipped?, event
      assert_not @project.approved?, event
      assert_equal "Fix #{i}", @project.review_note
    end
  end

  test "requeued puts a sent-back project back in the queue" do
    deliver "review.changes", id: "a"
    assert_not @project.reload.shipped?
    deliver "review.requeued", id: "b"
    assert_includes Project.waiting, @project.reload
    assert_nil @project.approved_seconds
  end

  test "ignores decisions about an older ship and never undoes a paid one" do
    deliver "review.approved", ship_id: "AR-0", id: "a"
    assert_response :no_content
    assert_not @project.reload.approved?

    @project.update!(approved_at: Time.current, fulfilled_at: Time.current)
    deliver "review.reverted", id: "b"
    assert @project.reload.fulfilled?
    assert @project.shipped?
    assert_equal "review.reverted", @project.ari_review["event"]
  end

  test "copies corrected fields only, records fraud, accepts unknown events" do
    deliver "ship.updated", id: "a", changes: [ { field: "title" }, { field: "track" } ], ship: { title: "New", description: "Not listed" }
    assert_equal [ "New", "A robot" ], @project.reload.values_at(:name, :description)
    deliver "review.fraud", id: "b", fraud: { verdict: "failed" }
    assert_equal "failed", @project.reload.ari_review.dig("fraud", "verdict")
    deliver "review.something_new", id: "c"
    assert_response :no_content
  end

  test "unknown project is a 404" do
    deliver "review.approved", external_id: "clanker-999999999"
    assert_response :not_found
    deliver "review.approved", external_id: "nonsense"
    assert_response :not_found
  end

  test "submit signs the exact body and leaves out private details" do
    @project.update!(ari_id: nil)
    @answers << [ 202, { "id" => "AR-9" } ]
    Ari.submit(@project, thumbnail_url: "https://example.com/s")
    uri, request = @requests.sole
    assert_equal "https://webhooks.ari.hackclub.com/api/ingest/prog", uri.to_s
    assert_equal OpenSSL::HMAC.hexdigest("SHA256", "whsec_out", "#{request["X-Ari-Timestamp"]}.#{request.body}"), request["X-Ari-Signature"]
    body = JSON.parse(request.body)
    assert_equal "clanker-#{@project.id}", body["external_id"]
    assert_equal({ "email" => "maker@example.com", "name" => "Maker", "slack_id" => "U1", "hackatime_id" => "42" }, body["maker"])
    assert_equal "AR-9", @project.reload.ari_id
  end

  test "a failed submit is kept for admins, who can send again" do
    @project.update!(ari_id: nil)
    @answers << [ 422, { "error" => "invalid_payload", "field" => "maker.slack_id" } ]
    Ari.submit(@project, thumbnail_url: "https://example.com/s")
    assert_match "maker.slack_id", @project.reload.ari_error

    as_admin
    get "/admin/projects"
    assert_select "form[action=?]", send_to_ari_admin_project_path(@project)
    @answers << [ 202, { "id" => "AR-2" } ]
    post send_to_ari_admin_project_path(@project)
    assert_equal [ "AR-2", nil ], @project.reload.values_at(:ari_id, :ari_error)
  end

  test "deciding here withdraws from Ari, unless Ari can't let go" do
    as_admin
    @answers.push([ 404, {} ], [ 200, { "phase" => "second_pass" } ])
    post approve_admin_project_path(@project)
    assert_not @project.reload.approved?
    @answers << Ari::Error.new("Couldn't reach Ari")
    post approve_admin_project_path(@project)
    assert_not @project.reload.approved?
    @answers << [ 200, { "status" => "withdrawn" } ]
    post approve_admin_project_path(@project)
    assert @project.reload.approved?
    assert_nil @project.ari_id

    deliver "review.changes"
    assert @project.reload.approved?, "a late decision from Ari must not override the admin"
  end

  test "admin list and CSV show Ari's hours" do
    deliver "review.approved", review: { approved_seconds: 9000, justification: { technical_features: "Built a robot arm" } }
    as_admin
    get "/admin/projects", params: { tab: "approved" }
    assert_select ".flash", /Ari approved fewer hours/
    get "/admin/projects.csv", params: { tab: "approved" }
    row = CSV.parse(response.body, headers: true).first
    assert_equal "2.5", row["Override Hours Spent"]
    assert_includes row["Override Hours Spent Justification"], "Built a robot arm"
  end

  test "screenshot link works logged out, but only with a real token" do
    get ari_screenshot_path(@project.signed_id(purpose: :ari_screenshot))
    assert_response :redirect
    get ari_screenshot_path(@project.signed_id)
    assert_response :not_found
  end

  test "shipping again sends a fresh ship to Ari, and survives Ari being down" do
    @project.update!(shipped_at: nil, ari_review: { event: "review.changes" }, approved_seconds: 60)
    @user.update!(hca_token: "t", first_name: "M", last_name: "K", birthday: "2011-01-01", verification_status: "verified",
      address_line1: "1 St", city: "X", postal_code: "1", country: "US")
    identity = Providers.method(:hack_club_identity)
    Providers.define_singleton_method(:hack_club_identity) { |_| raise OauthClient::Error, "offline" }
    log_in_as(@user)

    @answers << Ari::Error.new("Couldn't reach Ari")
    post ship_project_path(@project), params: { project: { description: "Better robot" } }
    assert_redirected_to feedback_project_path(@project)
    @project.reload
    assert @project.shipped?
    assert_equal [ nil, "Couldn't reach Ari", {}, nil ], @project.values_at(:ari_id, :ari_error, :ari_review, :approved_seconds)

    body = JSON.parse(@requests.sole.last.body)
    assert_equal "Better robot", body["description"]
    get body["thumbnail_url"]
    assert_response :redirect
  ensure
    Providers.define_singleton_method(:hack_club_identity, identity) if identity
  end

  private

  def stub_ari(name, &block)
    (@restore ||= {})[name] ||= Ari.method(name)
    Ari.define_singleton_method(name, &block)
  end

  def as_admin
    log_in_as User.create!(hca_id: "admin", email: "admin@example.com", admin: true)
  end

  def log_in_as(user)
    @real_current_user = ApplicationController.instance_method(:current_user)
    ApplicationController.define_method(:current_user) { user }
  end

  def deliver(event, id: "d", secret: "whsec_in", at: Time.current, ship_id: "AR-1", external_id: "clanker-#{@project.id}", **extra)
    body = { event: event, id: ship_id, external_id: external_id, review: {} }.merge(extra).to_json
    post "/webhooks/ari", params: body, headers: { "Content-Type" => "application/json", "X-Ari-Delivery-Id" => id,
      "X-Ari-Timestamp" => at.to_i.to_s, "X-Ari-Signature" => OpenSSL::HMAC.hexdigest("SHA256", secret, "#{at.to_i}.#{id}.#{body}") }
  end
end
