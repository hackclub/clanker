# $20 plans went from 3 hours to 4. Projects that had already shipped by then keep needing 3, including
# ones that were sent back since (those have a review note).
class KeepThreeHoursForShippedProjects < ActiveRecord::Migration[8.1]
  def up
    add_column :projects, :three_hour_deal, :boolean, default: false, null: false
    execute "UPDATE projects SET three_hour_deal = TRUE WHERE shipped_at IS NOT NULL OR review_note IS NOT NULL"
  end

  def down
    remove_column :projects, :three_hour_deal
  end
end
