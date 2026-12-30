require "test_helper"

class HotwireTest < ActionDispatch::IntegrationTest
  REAL_CURRENT_USER = ApplicationController.instance_method(:current_user)

  setup do
    @admin = admin = User.create!(hca_id: "ada", first_name: "Ada", last_name: "Test", admin: true)
    ApplicationController.define_method(:current_user) { @current_user ||= User.find(admin.id) }
  end

  teardown { ApplicationController.define_method(:current_user, REAL_CURRENT_USER) }

  test "admin pages are never recorded, and Turbo loads the page again on the way in and out" do
    { "/" => "on", "/projects" => "on", "/admin" => "off", "/admin/users" => "off", "/admin/stats" => "off" }.each do |page, recording|
      get page
      assert_response :success
      assert_select "meta[name=session-recording][content=#{recording}][data-turbo-track=reload]", 1, page
      assert_select "body[data-analytics-recording-value=#{recording == "on"}]", 1, page
    end
  end

  test "the only inline scripts are the import map and the line that starts it" do
    get "/"
    assert_equal [ "importmap", "module" ], css_select("script:not([src])").map { |script| script["type"] }
    assert_select "meta[name=turbo-prefetch][content=false]"
  end

  test "links that lead to another site skip Turbo, which can't follow them" do
    @admin.projects.create!(name: "Robot", plan: "claude_pro") # linking Hackatime comes after naming a project
    get "/projects"
    assert_select "a[href='/hackatime/connect'][data-turbo=false]"
    ApplicationController.define_method(:current_user) { nil }
    get "/start"
    assert_select "form[action='/start'][data-turbo=false]"
    get "/continue"
    assert_select "a[href='/auth/hackclub'][data-turbo=false]"
  end

  test "the review page is always a real page load, with its panels in frames" do
    maker = User.create!(hca_id: "maker", first_name: "Maker", last_name: "Test")
    project = maker.projects.create!(name: "Robot", description: "A robot", repo_url: "https://example.com/robot", playable_url: "https://example.com/play",
      plan: "claude_pro", hackatime_projects: [ "robot" ], tracked_seconds: 4 * 3600, ai_seconds: 0)
    project.ship!
    path = "/admin/submissions/#{project.submissions.first.id}"
    get path
    assert_select "meta[name=turbo-visit-control][content=reload]"
    assert_select ".review[data-turbo=false]"
    %w[readme github ships].each { |panel| assert_select "turbo-frame#panel_#{panel}[src='#{path}/#{panel}']" }
    get "#{path}/github" # not a GitHub repo, so this is the error, which has to be in the frame too
    assert_select "turbo-frame#panel_github"
  end
end
