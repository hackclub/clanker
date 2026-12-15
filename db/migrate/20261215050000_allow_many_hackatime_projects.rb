class AllowManyHackatimeProjects < ActiveRecord::Migration[8.1]
  def up
    add_column :projects, :hackatime_projects, :string, array: true, default: [], null: false
    execute "UPDATE projects SET hackatime_projects = ARRAY[hackatime_project] WHERE hackatime_project IS NOT NULL AND hackatime_project <> ''"
    remove_column :projects, :hackatime_project
  end

  def down
    add_column :projects, :hackatime_project, :string
    execute "UPDATE projects SET hackatime_project = hackatime_projects[1]"
    remove_column :projects, :hackatime_projects
  end
end
