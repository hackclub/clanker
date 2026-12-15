# A Hackatime account can be linked to only one Clanker account, so the same hours can't be claimed twice.
class OneHackatimeAccountPerUser < ActiveRecord::Migration[8.1]
  def change
    add_index :users, :hackatime_uid, unique: true, where: "hackatime_uid IS NOT NULL AND hackatime_uid <> ''"
  end
end
