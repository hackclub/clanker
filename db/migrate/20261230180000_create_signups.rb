class CreateSignups < ActiveRecord::Migration[8.1]
  def change
    create_table :signups do |t|
      t.text :email, null: false, index: { unique: true } # encrypted, so longer than an email
      t.string :plan
      t.timestamps
      t.index :updated_at
    end
  end
end
