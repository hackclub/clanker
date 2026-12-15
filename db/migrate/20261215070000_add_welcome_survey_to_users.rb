class AddWelcomeSurveyToUsers < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :welcome_survey, :jsonb, default: {}, null: false
  end
end
