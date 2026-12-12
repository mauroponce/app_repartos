raise "CRM browser fixtures require test" unless Rails.env.test?

action, identifier = ARGV
if action == "create"
  token = SecureRandom.hex(6)
  admin = PlatformAdmin.create!(name: "Operador CRM sintético", email_address: "crm-browser-#{token}@example.test", password: "Platform-test-2026")
  puts({ admin_id: admin.id, email: admin.email_address, password: "Platform-test-2026", token: token }.to_json)
elsif action == "cleanup"
  admin = PlatformAdmin.find_by(id: identifier)
  raise "Unexpected CRM fixture" unless admin&.email_address&.start_with?("crm-browser-")
  PlatformProspect.where(source: "crm-browser-#{admin.id}").find_each do |prospect|
    company = prospect.company
    prospect.destroy!
    if company
      company.update!(primary_administrator: nil)
      company.users.destroy_all
      company.destroy!
    end
  end
  admin.destroy!
end
