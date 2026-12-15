class AddShippingDetails < ActiveRecord::Migration[8.1]
  def change
    change_table :users do |t|
      t.string :first_name
      t.string :last_name
      # Encrypted personal details (see User).
      t.text :birthday
      t.text :address_line1
      t.text :address_line2
      t.text :city
      t.text :state
      t.text :postal_code
      t.text :country
      t.string :verification_status
      t.boolean :ysws_eligible
      t.string :hackatime_trust_level
    end
    add_column :projects, :playable_url, :string
    remove_column :projects, :baseline_seconds, :integer
  end
end
