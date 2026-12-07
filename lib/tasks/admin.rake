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

  desc "Delete expired admin sessions"
  task prune_sessions: :environment do
    count = AdminSession.expired.delete_all
    puts "Deleted #{count} expired admin session(s)"
  end
end
