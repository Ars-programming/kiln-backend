# Public host names of the API, read from APP_HOST (comma-separated).
# Loaded from config/application.rb so environment files and mailers can use it.
#
# In production these become config.hosts (Host header / DNS rebinding protection).
# A leading dot allows the domain and all of its subdomains, e.g. ".example.com".
module KilnHosts
  module_function

  def list(env = ENV)
    env["APP_HOST"].to_s.split(",").map(&:strip).reject(&:empty?)
  end

  # First configured host without a leading dot, for links and sender addresses.
  def primary(env = ENV)
    list(env).first&.delete_prefix(".")
  end
end
