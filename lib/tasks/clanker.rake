namespace :clanker do
  desc "Make someone an admin (they must have logged in once): bin/rails \"clanker:admin[someone@example.com]\""
  task :admin, [ :email ] => :environment do |_, args|
    user = User.find_by(email: args[:email].to_s.strip) or abort "Nobody has logged in with #{args[:email].inspect} yet."
    user.update!(admin: true)
    puts "#{user.email} is now an admin. The review page is at /admin."
  end
end
