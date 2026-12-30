require "test_helper"

class ProjectsTest < ActionDispatch::IntegrationTest
  REAL_CURRENT_USER = ApplicationController.instance_method(:current_user)

  setup do
    @maker = id = User.create!(hca_id: "maker", first_name: "Maker", last_name: "Test")
    ApplicationController.define_method(:current_user) { @current_user ||= User.find(id.id) }
  end

  teardown { ApplicationController.define_method(:current_user, REAL_CURRENT_USER) }

  test "a new project only needs a name and a plan" do
    get "/projects/new"
    assert_response :success
    assert_select "[name='project[name]']"
    assert_select "[name='project[plan]']"
    %w[repo_url description playable_url screenshot].each { |field| assert_select "[name='project[#{field}]']", 0, field }

    post "/projects", params: { project: { name: "Robot", plan: "claude_pro" } }
    assert_redirected_to "/projects"
    follow_redirect!
    assert_includes response.body, "Robot"

    get "/projects/#{@maker.projects.first.id}/edit"
    %w[repo_url description playable_url screenshot].each { |field| assert_select "[name='project[#{field}]']", 1, field }
  end

  test "the users page works for a project without a repo" do
    @maker.projects.create!(name: "Robot", plan: "claude_pro")
    @maker.update!(admin: true)
    get "/admin/users"
    assert_response :success
    assert_includes response.body, "Robot"
    assert_select "a", text: "repo", count: 0
  end

  test "a repo link is still needed to ship, and has to be a link" do
    project = @maker.projects.create!(name: "Robot", plan: "claude_pro", repo_url: "")
    project.valid?(:ship)
    assert_includes project.errors.full_messages, "Repo link can't be blank"
    project.repo_url = "my repo"
    assert_not project.valid?
    project.repo_url = "https://github.com/maker/robot"
    project.valid?(:ship)
    assert_empty project.errors[:repo_url]
  end

  test "the repo link can be added while shipping" do
    @maker.update!(hca_token: "token", last_name: "Test", birthday: 16.years.ago.to_date.iso8601, verification_status: "verified",
      address_line1: "15 Falls Road", city: "Shelburne", country: "US", postal_code: "05482")
    project = @maker.projects.create!(name: "Robot", plan: "claude_pro", description: "A robot", playable_url: "https://example.com/play",
      hackatime_projects: [ "robot" ], tracked_seconds: 4 * 3600)
    project.screenshot.attach(io: StringIO.new("\x89PNG\r\n\x1A\n".b), filename: "robot.png", content_type: "image/png")
    with_identity do
      get "/projects/#{project.id}/ship"
      assert_select "[name='project[repo_url]']", 1
      post "/projects/#{project.id}/ship", params: { project: { repo_url: "" } }
      assert_response :unprocessable_entity
      assert_not project.reload.shipped?
      post "/projects/#{project.id}/ship", params: { project: { repo_url: "https://github.com/maker/robot" } }
      assert_redirected_to "/projects/#{project.id}/feedback"
      assert_equal "https://github.com/maker/robot", project.submissions.first.repo_url
    end
  end

  test "linking Hackatime leads straight to the first project" do
    link = lambda do
      client = Object.new
      client.define_singleton_method(:exchange) { |**| "token" }
      client.define_singleton_method(:get) { |*| { "id" => 42 } }
      real = Providers.method(:hackatime)
      state = HackatimeController.instance_method(:valid_oauth_state?)
      Providers.define_singleton_method(:hackatime) { client }
      HackatimeController.define_method(:valid_oauth_state?) { true }
      get "/hackatime/callback", params: { code: "x" }
    ensure
      Providers.define_singleton_method(:hackatime, real)
      HackatimeController.define_method(:valid_oauth_state?, state)
    end
    link.call
    assert_redirected_to "/projects/new"
    @maker.projects.create!(name: "Robot", plan: "claude_pro")
    link.call
    assert_redirected_to "/projects"
  end

  private

  # Hack Club Auth can't be reached in tests, so the person's saved details are used.
  def with_identity
    real = Providers.method(:hack_club_identity)
    Providers.define_singleton_method(:hack_club_identity) { |_| raise OauthClient::Error, "offline" }
    yield
  ensure
    Providers.define_singleton_method(:hack_club_identity, real)
  end
end
