class AddSurveyToProjects < ActiveRecord::Migration[8.1]
  def change
    add_column :projects, :nps_score, :integer
    add_column :projects, :doing_well, :text
    add_column :projects, :improve, :text
    add_column :projects, :heard_from, :text
  end
end
