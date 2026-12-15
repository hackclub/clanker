class CreateUsers < ActiveRecord::Migration[8.1]
  def change
    create_table :users do |t|
      t.string :hca_id
      t.string :email
      t.string :name
      t.string :slack_id
      t.string :hackatime_uid
      t.text :hackatime_token

      t.timestamps
    end
    add_index :users, :hca_id, unique: true
  end
end
