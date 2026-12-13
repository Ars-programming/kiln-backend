# Fictional sample inquiries for demonstrating the admin panel (bin/rails demo:seed).
# Every address uses a reserved ".example" domain (RFC 2606), so no real person is
# named or emailed. Never runs in production.
module KilnDemo
  class ProductionError < StandardError; end

  # days_ago / hour: when the inquiry "arrived", relative to now (app time zone).
  INQUIRIES = [
    { name: "Maya Chen", email: "maya@northwind.example", company: "Northwind Studio", service: "Website",
      message: "We are launching a new product line in spring and need a fast, editorial marketing website with a small CMS.",
      status: "pending", days_ago: 0, hour: 9 },
    { name: "Jonas Weber", email: "jonas@alpenrad.example", company: "Alpenrad Bikes", service: "Brand identity",
      message: "Our bike shop is opening a second location. We would like a refreshed logo, colours and signage system.",
      status: "pending", days_ago: 1, hour: 14 },
    { name: "Lucía Romero", email: "lucia@casaverde.example", company: "Casa Verde", service: "Website",
      message: "Small family restaurant looking for a simple website with our menu, opening hours and table reservations.",
      status: "pending", days_ago: 2, hour: 11 },
    { name: "Daniel Okafor", email: "daniel@ledgerly.example", company: "Ledgerly", service: "Product design",
      message: "We are redesigning the dashboard of our invoicing app and need help with UX research and new flows.",
      status: "read", days_ago: 3, hour: 16 },
    { name: "Sofia Petrosyan", email: "sofia@arevtea.example", company: "Arev Tea House", service: "Brand identity",
      message: "Looking for packaging design and a visual identity for a new line of mountain herb teas.",
      status: "pending", days_ago: 4, hour: 10 },
    { name: "Tom Brennan", email: "tom@harbourlight.example", company: "Harbourlight Films", service: "Website",
      message: "Portfolio website for a documentary production company, with video case studies and a press page.",
      status: "read", days_ago: 6, hour: 13 },
    { name: "Aiko Tanaka", email: "aiko@kumo.example", company: "Kumo Wellness", service: "Product design",
      message: "We need a booking flow for a meditation app. Wireframes exist; we want a polished, accessible UI.",
      status: "read", days_ago: 8, hour: 15 },
    { name: "Ravi Menon", email: "ravi@spicetrail.example", company: "Spice Trail", service: "Something else",
      message: "Could you help with a launch campaign: social templates, a landing page and a short motion teaser?",
      status: "pending", days_ago: 9, hour: 12 },
    { name: "Elena Novak", email: "elena@studio-nova.example", company: nil, service: "Website",
      message: "Freelance architect here. I would like a minimal portfolio site that shows large project photography.",
      status: "read", days_ago: 12, hour: 17 },
    { name: "Marcus Hill", email: "marcus@ironpeak.example", company: "Iron Peak Gym", service: "Brand identity",
      message: "Rebrand for a local gym chain: new logo, merchandise designs and a style guide for our coaches.",
      status: "archived", days_ago: 15, hour: 10 },
    { name: "Hannah Schulz", email: "hannah@lumen-labs.example", company: "Lumen Labs", service: "Product design",
      message: "Early-stage startup building a lab inventory tool. We need a clickable prototype for investor demos.",
      status: "read", days_ago: 18, hour: 14 },
    { name: "Omar Haddad", email: "omar@saffron-and-salt.example", company: "Saffron & Salt", service: "Website",
      message: "Online shop for our spice blends. Around 40 products, simple checkout, and a recipes section.",
      status: "archived", days_ago: 22, hour: 11 },
    { name: "Grace Lindqvist", email: "grace@fjordline.example", company: "Fjordline Travel", service: "Something else",
      message: "We are interested in an ongoing design retainer for newsletters, ads and seasonal campaign pages.",
      status: "read", days_ago: 26, hour: 9 },
    { name: "Peter Ivanov", email: "peter@quietcode.example", company: "QuietCode", service: "Website",
      message: "Developer tools company needs a documentation site and a homepage that explains the product clearly.",
      status: "archived", days_ago: 30, hour: 16 }
  ].freeze

  EMAILS = INQUIRIES.map { |attrs| attrs[:email] }.freeze

  module_function

  # Adds the sample inquiries that are not there yet. Returns how many were created.
  def seed!(now: Time.current)
    guard!
    created = 0
    INQUIRIES.each do |attrs|
      next if Inquiry.exists?(email: attrs[:email])

      arrived = (now - attrs[:days_ago].days).change(hour: attrs[:hour], min: 15 + attrs[:email].length % 40)
      arrived = now - 30.minutes if arrived > now
      Inquiry.create!(
        attrs.slice(:name, :email, :company, :service, :message, :status).merge(
          created_at: arrived, updated_at: arrived,
          read_at: (arrived + 2.hours if %w[read archived].include?(attrs[:status])),
          archived_at: (arrived + 3.days if attrs[:status] == "archived")
        )
      )
      created += 1
    end
    created
  end

  # Removes only the sample inquiries (matched by their exact addresses). Returns the count.
  def clear!
    guard!
    Inquiry.where(email: EMAILS).delete_all
  end

  def guard!
    raise ProductionError, "Demo data is not available in production." if Rails.env.production?
  end
end
