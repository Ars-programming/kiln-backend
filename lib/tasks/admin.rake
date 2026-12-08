namespace :admin do
  desc "Create an admin user from ADMIN_EMAIL, ADMIN_NAME, ADMIN_PASSWORD (and optional ADMIN_ROLE)"
  task create: :environment do
    missing = %w[ADMIN_EMAIL ADMIN_NAME ADMIN_PASSWORD].select { |k| ENV[k].to_s.strip.empty? }
    abort "Missing required environment variables: #{missing.join(', ')}" if missing.any?

    admin = AdminUser.new(
      email: ENV["ADMIN_EMAIL"],
      name: ENV["ADMIN_NAME"],
      password: ENV["ADMIN_PASSWORD"],
      role: ENV.fetch("ADMIN_ROLE", "admin")
    )

    if admin.save
      puts "Created admin #{admin.email} (role: #{admin.role})"
    else
      abort "Could not create admin: #{admin.errors.full_messages.to_sentence}"
    end
  end

  desc "Set a new admin password (hidden prompt) and revoke that admin's sessions"
  task :reset_password, [ :email ] => :environment do |_task, args|
    revoked = AdminMaintenance.new.reset_password(args[:email])
    puts "Password updated for #{args[:email].to_s.strip.downcase}. Revoked #{revoked} session(s)."
  rescue AdminMaintenance::Error => e
    abort e.message
  end

  desc "Log out an admin everywhere (admin:revoke_sessions[email]) or every admin (admin:revoke_sessions[all])"
  task :revoke_sessions, [ :email ] => :environment do |_task, args|
    revoked = AdminMaintenance.new.revoke_sessions(args[:email])
    puts "Revoked #{revoked} session(s)."
  rescue AdminMaintenance::Error => e
    abort e.message
  end

  desc "Delete expired admin sessions"
  task prune_sessions: :environment do
    count = PruneAdminSessionsJob.perform_now
    puts "Deleted #{count} expired admin session(s)"
  end
end
