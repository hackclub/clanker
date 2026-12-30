class CreateEmails < ActiveRecord::Migration[8.1]
  def change
    create_table :emails do |t|
      t.text :address, null: false, index: { unique: true } # encrypted, so longer than an email
      t.datetime :created_at, null: false
    end
  end
end
