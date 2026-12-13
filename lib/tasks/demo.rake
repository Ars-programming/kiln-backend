# Fictional sample inquiries for demonstrating the admin panel (see lib/kiln_demo.rb).
# Development and test only: both tasks refuse to run in production.
namespace :demo do
  desc "Add 14 fictional sample inquiries (safe to run twice; never in production)"
  task seed: :environment do
    created = KilnDemo.seed!
    puts "Added #{created} sample inquiries (#{KilnDemo::INQUIRIES.size - created} were already there)."
  rescue KilnDemo::ProductionError => e
    abort e.message
  end

  desc "Remove the fictional sample inquiries again (other inquiries are kept)"
  task clear: :environment do
    puts "Removed #{KilnDemo.clear!} sample inquiries."
  rescue KilnDemo::ProductionError => e
    abort e.message
  end
end
