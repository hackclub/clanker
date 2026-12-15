class CreateCacheAndSessionEpoch < ActiveRecord::Migration[8.1]
  def change
    # Solid Cache's table, kept in the main database.
    create_table :solid_cache_entries do |t|
      t.binary :key, limit: 1024, null: false
      t.binary :value, limit: 536870912, null: false
      t.datetime :created_at, null: false
      t.integer :key_hash, limit: 8, null: false
      t.integer :byte_size, limit: 4, null: false
      t.index :byte_size
      t.index [ :key_hash, :byte_size ]
      t.index :key_hash, unique: true
    end

    # Bumping this logs the person out everywhere.
    add_column :users, :session_epoch, :integer, default: 0, null: false
  end
end
