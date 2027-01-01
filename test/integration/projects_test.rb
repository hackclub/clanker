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
      assert_response :unprocessable_entity
      assert_select ".errors li", /What you made needs a pick/
      post "/projects/#{project.id}/ship", params: { project: { kind: "website" } }
      assert_redirected_to "/projects/#{project.id}/feedback"
      assert_equal "https://github.com/maker/robot", project.submissions.first.repo_url
    end
  end

  test "the ship page and the edit form say what the link has to be for what they made" do
    @maker.update!(hca_token: "token")
    project = @maker.projects.create!(name: "Robot", plan: "claude_pro", hackatime_projects: [ "robot" ], tracked_seconds: 4 * 3600)
    with_identity do
      %w[ship edit].each do |page|
        project.update!(kind: nil)
        get "/projects/#{project.id}/#{page}"
        assert_select "select[name='project[kind]'] option", ProjectKind.all.size + 1
        assert_equal [ "" ], css_select("[data-kind-target=rules]:not([hidden])").map { |rules| rules["data-kind"] }, page
        project.update!(kind: "hardware")
        get "/projects/#{project.id}/#{page}"
        assert_select "select option[selected][value=hardware]"
        assert_select "[data-kind-target=rules]:not([hidden])", { count: 1, text: /A video of it working.*parts list/m }, page
      end
      post "/projects/#{project.id}/ship", params: { then: "stay", project: { kind: "spaceship" } }
      assert_response :unprocessable_entity
      assert_equal "hardware", project.reload.kind
    end
  end

  test "links that never count for a kind of project can't ship, and the rest is up to a reviewer" do
    video, repo, release = "https://youtu.be/abc", "https://github.com/maker/robot", "https://github.com/maker/robot/releases/tag/v1"
    { video => %w[website desktop cli library extension bot mod self_hosted contribution],
      repo => %w[website desktop mobile cli library extension mod contribution], release => [] }.each do |url, refused|
      ProjectKind.keys.each do |kind|
        project = Project.new(kind: kind, playable_url: url)
        project.valid?(:ship)
        assert_equal refused.include?(kind), project.errors[:playable_url].any?, "#{kind}: #{url}"
      end
    end
    project = Project.new(playable_url: "https://www.youtube.com/watch?v=abc")
    project.valid?(:ship)
    assert_empty project.errors[:playable_url], "projects without a kind only need to pick one"
  end

  test "leaving the ship page for the age check or the address saves it first" do
    @maker.update!(hca_token: "token", birthday: 16.years.ago.to_date.iso8601)
    project = @maker.projects.create!(name: "Robot", plan: "claude_pro", hackatime_projects: [ "robot" ], tracked_seconds: 4 * 3600)
    path = "/projects/#{project.id}/ship"
    with_identity do
      get path
      assert_select "form button[formnovalidate][name=then]" do |buttons|
        assert_equal %w[stay verify address later], buttons.map { |button| button["value"] }, "Enter presses the first one, which has to be harmless"
      end
      assert_select "form input[type=submit][disabled]"

      back = CGI.escape("http://www.example.com#{path}")
      post path, params: { then: "verify", project: { description: "A robot", repo_url: "", playable_url: "", screenshot: png } }
      assert_redirected_to "https://auth.hackclub.com/portal/verify?return_to=#{back}"
      assert_equal "A robot", project.reload.description
      assert project.screenshot.attached?

      post path, params: { then: "address", project: { description: "A robot", repo_url: "https://github.com/maker/robot" } }
      assert_redirected_to "https://auth.hackclub.com/portal/address?return_to=#{back}"
      assert project.reload.screenshot.attached?, "not picking one again keeps the old one"

      get path
      assert_select "textarea", "A robot"
      assert_select "[name='project[repo_url]'][value='https://github.com/maker/robot']"

      post path, params: { then: "later", project: { description: "A robot that sings" } }
      assert_redirected_to "/projects"
      post path, params: { then: "https://evil.example", project: { description: "A robot that sings" } }
      assert_redirected_to path
      assert_equal [ "A robot that sings", nil ], [ project.reload.description, project.shipped_at ]
    end
  end

  test "a link that can't be saved is shown again instead of being lost" do
    @maker.update!(hca_token: "token")
    project = @maker.projects.create!(name: "Robot", plan: "claude_pro", hackatime_projects: [ "robot" ], tracked_seconds: 4 * 3600)
    post "/projects/#{project.id}/ship", params: { then: "verify", project: { description: "A robot", repo_url: "my repo" } }
    assert_response :unprocessable_entity
    assert_select ".errors li", /Repo link must be a link/
    assert_select "textarea", "A robot"
    assert_select "[name='project[repo_url]'][value='my repo']"
    assert_select "button[value=verify]"
  end

  test "a refused ship keeps what was filled in, and a shipped project can't be changed this way" do
    @maker.update!(hca_token: "token")
    project = @maker.projects.create!(name: "Robot", plan: "claude_pro", hackatime_projects: [ "robot" ], tracked_seconds: 4 * 3600)
    path = "/projects/#{project.id}/ship"
    with_identity { post path, params: { project: { description: "A robot", screenshot: png } } }
    assert_response :unprocessable_entity
    assert_not project.reload.shipped?
    assert_equal "A robot", project.description
    assert project.screenshot.attached?

    project.update!(shipped_at: Time.current)
    post path, params: { then: "stay", project: { description: "Something else" } }
    assert_redirected_to "/projects"
    assert_equal "A robot", project.reload.description
  end

  test "a picture that's too big gets a readable answer" do
    project = @maker.projects.create!(name: "Robot", plan: "claude_pro")
    get "/projects/#{project.id}/edit"
    assert_select "form[data-turbo=false] input[type=file]", 1, "Turbo would hide the answer below"
    assert_select "[data-controller=screenshot][data-screenshot-max-value='#{5.megabytes}']" do
      assert_select "input[type=file][data-action='screenshot#check'][data-screenshot-target=input]"
      assert_select "[role=alert][data-screenshot-target=problem]", ""
    end

    patch "/projects/#{project.id}", params: { project: { screenshot: png(6.megabytes) } }
    assert_response :unprocessable_entity
    assert_select ".errors li", /must be 5 MB or smaller/

    patch "/projects/#{project.id}", params: { project: { screenshot: png(9.megabytes) } }
    assert_response 413
    assert_equal "text/html", response.media_type
    assert_select "h1", "That picture is too big"
  end

  test "PostHog hears once when someone has really started, and once when they have their hours" do
    @maker.update!(hackatime_token: "token", hackatime_uid: "42")
    project = @maker.projects.create!(name: "Robot", plan: "claude_pro", hackatime_projects: [ "robot" ])
    events, capture = [], PostHog.method(:capture)
    real = %i[hackatime_stats hackatime_ai_seconds hackatime_days].index_with { |name| Providers.method(name) }
    seconds = 0
    PostHog.define_singleton_method(:capture) { |**event| events << event[:event] }
    Providers.define_singleton_method(:hackatime_stats) { |_| { totals: { "robot" => seconds }, trust_level: "blue" } }
    Providers.define_singleton_method(:hackatime_ai_seconds) { |*| 0 }
    Providers.define_singleton_method(:hackatime_days) { |*, **| {} }
    { 60 => [], 20 * 60 => %w[coding_started], 3600 => [], 4 * 3600 => %w[hours_reached], 5 * 3600 => [] }.each do |tracked, heard|
      seconds = tracked
      events.clear
      project.update!(synced_at: 1.hour.ago)
      get "/projects"
      assert_equal heard, events, tracked
    end
    events.clear
    project.destroy!
    post "/projects", params: { project: { name: "Robot", plan: "claude_pro", hackatime_projects: [ "robot" ] } }
    assert_equal %w[coding_started hours_reached project_created], events.sort
  ensure
    PostHog.define_singleton_method(:capture, capture)
    real.each { |name, method| Providers.define_singleton_method(name, method) }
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

  test "Orpheus says what matters most right now" do
    says = ->(words) { get "/projects"; assert_response :success; assert_select ".peek .says", words; assert_select ".peek img[alt='']", 1 }
    says.("hi, Maker!")
    project = @maker.projects.create!(name: "Robot", plan: "claude_pro")
    says.("this part's important!")
    project.update!(shipped_at: Time.current)
    says.("you shipped it!")
    @maker.projects.create!(name: "Synth", plan: "claude_pro")
    says.("psst, start here!")
  end

  private

  def png(size = 8)
    Rack::Test::UploadedFile.new(StringIO.new("\x89PNG\r\n\x1A\n".b.ljust(size, "\0")), "image/png", original_filename: "robot.png")
  end

  # Hack Club Auth can't be reached in tests, so the person's saved details are used.
  def with_identity
    real = Providers.method(:hack_club_identity)
    Providers.define_singleton_method(:hack_club_identity) { |_| raise OauthClient::Error, "offline" }
    yield
  ensure
    Providers.define_singleton_method(:hack_club_identity, real)
  end
end
