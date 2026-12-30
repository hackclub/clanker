class AddKindToProjects < ActiveRecord::Migration[8.1]
  def change
    # What they made (ProjectKind). Empty for projects that shipped before we asked.
    add_column :projects, :kind, :string
  end
end
