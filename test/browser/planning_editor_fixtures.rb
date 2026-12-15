raise "Browser fixtures cannot run in production" if Rails.env.production?
action, identifier = ARGV
if action.in?(%w[create_lima create_lima_today create_sixty])
  token = SecureRandom.hex(6)
  company = Company.create!(name: "Planificador Browser Test", province: "Buenos Aires", depot_latitude: -34.768, depot_longitude: -58.402,
    routing_departure: "08:00", routing_return_to_depot: true)
  manager = company.users.create!(name: "Administración", email_address: "pwa-test-editor-#{token}@example.test", role: :administrator, password: "Routes-test-2026")
  company.update!(primary_administrator: manager)
  drivers = 5.times.map { |index| company.users.create!(name: [ "Ana", "Bruno", "Carla", "Diego", "Elena" ][index], email_address: "pwa-test-editor-driver-#{index}-#{token}@example.test", role: :driver, password: "Routes-test-2026") }
  date = company.local_date + ((3 - company.local_date.cwday) % 7)
  date += 7 if date == company.local_date
  date = company.local_date if action == "create_lima_today"
  orders = []
  (action == "create_sixty" ? 60 : 1).times do |index|
    profile = if action == "create_sixty"
      company.driver_profiles.find_or_create_by!(name_key: "chofer-#{index % 5}") { |row| row.name = drivers[index % 5].name; row.user = drivers[index % 5] }
    end
    customer = company.customers.create!(name: index.zero? ? "Lima Market" : "Comercio #{index + 1}", address: index.zero? ? "Meeks 1350" : "Calle de prueba #{index + 1}", city: "Temperley",
      latitude: (action == "create_sixty" ? -34.768 - index * 0.0003 : nil), longitude: (action == "create_sixty" ? -58.402 - index * 0.0002 : nil))
    orders << company.delivery_orders.create!(customer: customer, driver_profile: profile, scheduled_date: date, preferred_time: "10:30",
      delivery_order_items_attributes: [ { description: "Cajas", unit: "box", quantity: 3 }, { description: "Bebida", unit: "l", quantity: "7.25" } ])
  end
  puts({ company_id: company.id, date: date.iso8601, manager_email: manager.email_address, password: "Routes-test-2026", driver_ids: drivers.map(&:id), driver_emails: drivers.map(&:email_address), order_ids: orders.map(&:id), customer_id: orders.first.customer_id }.to_json)
elsif action == "inspect_editor"
  company = Company.find(identifier)
  raise "Unexpected fixture tenant" unless company.users.where("email_address LIKE ?", "pwa-test-editor-%@example.test").exists?
  puts({ runs: company.delivery_runs.order(:id).map { |run| { id: run.id, status: run.status, driver_id: run.driver_id, departure: run.planning_departure, order_ids: run.delivery_orders.pluck(:id), proposals: run.route_optimization_proposals.count } },
    orders: company.delivery_orders.order(:id).pluck(:id, :visit_id, :status, :customer_address), customers: company.customers.order(:id).pluck(:id, :latitude, :longitude) }.to_json)
elsif action == "inspect_packages"
  company = Company.find(identifier)
  raise "Unexpected fixture tenant" unless company.users.where("email_address LIKE ?", "pwa-test-editor-%@example.test").exists?
  order = company.delivery_orders.order(:id).first!
  puts({ package_count: order.package_count, items: order.delivery_order_items.order(:id).pluck(:description, :unit, :quantity),
    run_count: company.delivery_runs.count }.to_json)
elsif action == "add_order"
  company = Company.find(identifier)
  raise "Unexpected fixture tenant" unless company.users.where("email_address LIKE ?", "pwa-test-editor-%@example.test").exists?
  customer = company.customers.create!(name: "Autoservicio del Barrio", address: "Alsina 420", city: "Banfield",
    latitude: -34.744, longitude: -58.385, location_verification: "manual")
  order = company.delivery_orders.create!(customer: customer, scheduled_date: company.delivery_orders.first!.scheduled_date,
    window_start: "07:00", window_end: "10:00", delivery_order_items_attributes: [ { description: "Bolsas", unit: "bag", quantity: 6 } ])
  puts({ order_id: order.id, customer_id: customer.id }.to_json)
elsif action == "add_visit_same_customer"
  company = Company.find(identifier)
  raise "Unexpected fixture tenant" unless company.users.where("email_address LIKE ?", "pwa-test-editor-%@example.test").exists?
  delivery = company.delivery_orders.order(:id).first!
  visit = company.delivery_orders.create!(customer: delivery.customer, scheduled_date: delivery.scheduled_date,
    operation_kind: "visit", load_units: 0, preferred_time: delivery.preferred_time)
  puts({ order_id: visit.id }.to_json)
elsif action.in?(%w[block_pending block_failed])
  company = Company.find(identifier)
  raise "Unexpected fixture tenant" unless company.users.where("email_address LIKE ?", "pwa-test-editor-%@example.test").exists?
  company.with_lock do
    run = company.delivery_runs.sole
    company.route_publications.find_or_initialize_by(delivery_run: run).update!(requested_by: company.users.administrator.first,
      state: action == "block_pending" ? "pending" : "failed", error_message: action == "block_failed" ? "OSRM sin conexión" : nil)
    run.update!(status: :assigned)
  end
elsif action == "change_revision"
  company = Company.find(identifier)
  raise "Unexpected fixture tenant" unless company.users.where("email_address LIKE ?", "pwa-test-editor-%@example.test").exists?
  company.delivery_runs.order(:id).first!.update!(name: "Cambio desde otra sesión")
else
  load Rails.root.join("test/browser/fixtures.rb")
end
