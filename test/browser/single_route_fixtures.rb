raise "Browser fixtures cannot run in production" if Rails.env.production?
action, identifier = ARGV
if action == "create_first_journey"
  token = SecureRandom.hex(6)
  company = Company.create!(name: "First Journey Browser Test")
  manager = company.users.create!(name: "Administración", email_address: "pwa-test-first-manager-#{token}@example.test",
    role: :administrator, password: "Routes-test-2026")
  company.update!(primary_administrator: manager)
  puts({ company_id: company.id, manager_email: manager.email_address, password: "Routes-test-2026" }.to_json)
elsif action == "create"
  token = SecureRandom.hex(6)
  company = Company.create!(name: "Single Route Browser Test")
  manager = company.users.create!(name: "Administrador", email_address: "pwa-test-single-route-manager-#{token}@example.test", role: :administrator, password: "Routes-test-2026")
  driver = company.users.create!(name: "Repartidor", email_address: "pwa-test-single-route-driver-#{token}@example.test", role: :driver, password: "Routes-test-2026")
  second_driver = company.users.create!(name: "Segundo repartidor", email_address: "pwa-test-single-route-driver-2-#{token}@example.test", role: :driver, password: "Routes-test-2026")
  points = [ [ -58.3816, -34.6037 ], [ -58.435, -34.609 ], [ -58.39, -34.606 ], [ -58.44, -34.601 ], [ -58.40, -34.61 ] ]
  orders = points.each_with_index.map do |(longitude, latitude), index|
    customer = company.customers.create!(name: "Parada OSRM #{index + 1}", address: "Punto aproximado #{index + 1}", city: "Buenos Aires", phone: "DEMO", latitude: latitude, longitude: longitude)
    company.delivery_orders.create!(customer: customer, scheduled_date: company.local_date, service_minutes: 5,
      delivery_order_items_attributes: [ { description: "Caja", unit: "box", quantity: 3 }, { description: "Harina", unit: "kg", quantity: 2.5 } ])
  end
  run = company.delivery_runs.new(name: "Prueba de optimización vial", scheduled_date: company.local_date, driver: driver, status: :draft)
  DeliveryRunPlanner.call(company: company, delivery_run: run, order_ids: orders.map(&:id))
  puts({ company_id: company.id, run_id: run.id, date: run.scheduled_date.iso8601, manager_email: manager.email_address, driver_email: driver.email_address, second_driver_id: second_driver.id, password: "Routes-test-2026",
    original_ids: run.visits.pluck(:id), orders: orders.map { |order| order.reload.attributes }, items: company.delivery_items.order(:id).map(&:attributes) }.to_json)
elsif action.in?([ "create_driver_work", "create_driver_work_unlinked" ])
  token = SecureRandom.hex(6)
  company = Company.create!(name: "Driver Work Browser Test")
  manager = company.users.create!(name: "Administrador", email_address: "pwa-test-single-route-manager-#{token}@example.test", role: :administrator, password: "Routes-test-2026")
  driver = company.users.create!(name: "María Repartidora", email_address: "pwa-test-single-route-driver-#{token}@example.test", role: :driver, password: "Routes-test-2026")
  linked = company.driver_profiles.create!(name: "María Repartidora", name_key: "maria-#{token}", user: (driver if action == "create_driver_work"))
  orphan = company.driver_profiles.create!(name: "María Repartidora", name_key: "importada-#{token}")
  located = company.customers.create!(name: "Almacén ubicado", address: "Calle 1", city: "Buenos Aires", latitude: -34.6037, longitude: -58.3816)
  missing = company.customers.create!(name: "Almacén sin punto", address: "Calle 2", city: "Buenos Aires")
  first = company.delivery_orders.create!(customer: located, driver_profile: linked, scheduled_date: company.local_date,
    delivery_order_items_attributes: [ { description: "Caja", unit: "box", quantity: 2 } ])
  visit = company.delivery_orders.create!(customer: located, driver_profile: linked, scheduled_date: company.local_date, operation_kind: "visit", load_units: 0)
  unlinked = company.delivery_orders.create!(customer: missing, driver_profile: orphan, scheduled_date: company.local_date,
    delivery_order_items_attributes: [ { description: "Caja", unit: "box", quantity: 1 } ])
  puts({ company_id: company.id, driver_id: driver.id, date: company.local_date.iso8601,
    linked_ids: [ first.id, visit.id ], unlinked_id: unlinked.id, profile_id: linked.id,
    manager_email: manager.email_address, password: "Routes-test-2026" }.to_json)
elsif action == "calculate"
  company = Company.find(identifier)
  raise "Unexpected fixture tenant" unless company.users.where("email_address LIKE ?", "pwa-test-single-route-manager-%@example.test").exists?
  proposal = company.route_optimization_proposals.order(:id).last!
  client = Object.new
  manual_points = proposal.delivery_run.visits.map { |visit| [ visit.customer.longitude.to_f, visit.customer.latitude.to_f ] }
  preferred_points = manual_points.first(1) + manual_points.drop(1).reverse
  client.define_singleton_method(:table) do |points|
    size = points.size
    preferred_edges = preferred_points.map { |point| points.index(point) }.each_cons(2).to_a
    matrix = Array.new(size) { |i| Array.new(size) { |j| i == j ? 0 : preferred_edges.include?([ i, j ]) ? 60 : 600 } }
    { durations: matrix, distances: matrix.map { |row| row.map { |value| value * 10 } } }
  end
  client.define_singleton_method(:route) { |points| { "geometry" => { "type" => "LineString", "coordinates" => points } } }
  proposal.update!(status: "ready", error_message: nil, result: RouteOptimization::Problem.new(proposal.delivery_run, settings: proposal.settings).calculate(client: client))
elsif action == "inspect"
  company = Company.find(identifier)
  raise "Unexpected fixture tenant" unless company.users.where("email_address LIKE ?", "pwa-test-single-route-manager-%@example.test").exists?
  proposal = company.route_optimization_proposals.order(:id).last!
  puts({ status: proposal.status, proposed_ids: proposal.result.dig("proposed", "visit_ids"), actual_ids: proposal.delivery_run.visits.pluck(:id),
    metrics: proposal.result.slice("original", "proposed"),
    orders: company.delivery_orders.order(:id).map(&:attributes), items: company.delivery_items.order(:id).map(&:attributes) }.to_json)
elsif action == "inspect_run"
  company = Company.find(identifier)
  raise "Unexpected fixture tenant" unless company.users.where("email_address LIKE ?", "pwa-test-single-route-manager-%@example.test").exists?
  run = company.delivery_runs.sole
  puts({ status: run.status, driver_id: run.driver_id, planning_departure: run.planning_departure, actual_ids: run.visits.order(:position).pluck(:id), proposals: run.route_optimization_proposals.count }.to_json)
else
  load Rails.root.join("test/browser/fixtures.rb")
end
