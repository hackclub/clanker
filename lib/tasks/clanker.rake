namespace :clanker do
  desc "Make someone an admin (they must have logged in once): bin/rails \"clanker:admin[someone@example.com]\""
  task :admin, [ :email ] => :environment do |_, args|
    user = User.find_by(email: args[:email].to_s.strip) or abort "Nobody has logged in with #{args[:email].inspect} yet."
    user.update!(admin: true)
    puts "#{user.email} is now an admin. The review page is at /admin."
  end

  desc "Copy shipped projects to Airtable now, instead of waiting for the next sync"
  task airtable: :environment do
    abort "Only production may write to the real Airtable table." unless Rails.env.production?
    puts "#{AirtableMirror.sync} rows changed."
  end

  desc "Send approved projects to Telescreen and read its results now, instead of waiting for the next sync"
  task telescreen: :environment do
    abort "Only production may send projects to the real Fraud Squad." unless Rails.env.production?
    Telescreen.sync
    puts "Done."
  end
end
