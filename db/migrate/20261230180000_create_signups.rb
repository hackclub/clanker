class CreateSignups < ActiveRecord::Migration[8.1]
  def change
    create_table :signups do |t|
      t.text :email, null: false, index: { unique: true } # encrypted, so longer than an email
      t.string :plan
      t.datetime :finished_at # when they logged in
      t.timestamps
    end
  end
end
