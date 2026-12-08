require "io/console"

# Command-line admin account maintenance used by lib/tasks/admin.rake.
# Passwords are only ever read from an interactive prompt with echo turned off
# (or from standard input when it is piped), never from arguments or environment
# variables, so they do not end up in shell history or process listings.
class AdminMaintenance
  class Error < StandardError; end

  def initialize(input: $stdin, output: $stdout)
    @input = input
    @output = output
  end

  # Sets a new password and revokes every session of that admin.
  # Returns the number of revoked sessions.
  def reset_password(email)
    admin = find_admin!(email, usage: 'bin/rails "admin:reset_password[you@example.com]"')
    password = prompt_secret("New password for #{admin.email} (min #{AdminUser::MIN_PASSWORD_LENGTH} characters): ")
    confirmation = prompt_secret("Repeat the new password: ")
    raise Error, "The passwords do not match. Nothing was changed." unless password == confirmation

    revoked = AdminUser.transaction do
      admin.password = password
      raise Error, "Password not changed: #{admin.errors.full_messages.to_sentence}" unless admin.save

      admin.admin_sessions.delete_all
    end
    LoginThrottle.new(admin.email).reset!
    revoked
  end

  # Revokes the sessions of one admin, or of all admins when email is "all".
  def revoke_sessions(email)
    return AdminSession.delete_all if email.to_s.strip.downcase == "all"

    find_admin!(email, usage: 'bin/rails "admin:revoke_sessions[you@example.com]" (or [all])').admin_sessions.delete_all
  end

  private
    def find_admin!(email, usage:)
      raise Error, "Give the admin's email, e.g. #{usage}" if email.to_s.strip.empty?

      AdminUser.find_by(email: email.to_s.strip.downcase) || raise(Error, "No admin account with that email.")
    end

    def prompt_secret(label)
      unless @input.tty? || @warned_visible
        @warned_visible = true
        @output.puts "Note: input is not an interactive console, so typing cannot be hidden. " \
                     "In Git Bash, run: winpty ruby bin/rails \"admin:reset_password[...]\" (or use PowerShell)."
      end
      @output.print(label)
      @output.flush
      line = @input.tty? ? @input.noecho(&:gets) : @input.gets
      @output.puts
      raise Error, "No password entered. Nothing was changed." if line.nil?

      line.chomp
    end
end
