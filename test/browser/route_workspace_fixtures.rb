raise "Browser fixtures cannot run in production" if Rails.env.production?
action, identifier = ARGV
if action == "create"
  token = "planner-browser-#{SecureRandom.hex(6)}"
  company = Company.create!(name: "Planificador Browser")
  manager = company.users.create!(name: "Administrador", email_address: "manager-#{token}@example.test", role: :administrator, password: "Planner-test-2026")
  driver = company.users.create!(name: "Repartidor", email_address: "driver-#{token}@example.test", role: :driver, password: "Planner-test-2026")
  date = identifier == "today" ? company.local_date : company.local_date + 1.day
  orders = 8.times.flat_map do |index|
    customer = company.customers.create!(name: "Cliente #{index + 1}", address: "Calle #{index + 1}", city: index.even? ? "Adrogué" : "Banfield",
      latitude: -34.79 + index * 0.009, longitude: -58.39 - index * 0.006, location_verification: "manual")
    (index < 4 ? 2 : 1).times.map do
      company.delivery_orders.create!(customer: customer, scheduled_date: date, service_minutes: 5,
        delivery_order_items_attributes: [ { description: "Caja", unit: "box", quantity: 1 } ])
    end
  end
  puts({ company_id: company.id, email: manager.email_address, driver_email: driver.email_address, password: "Planner-test-2026", driver_id: driver.id, date: date, order_ids: orders.map(&:id) }.to_json)
elsif action == "calculate"
  company = Company.find(identifier)
  raise "Unexpected fixture tenant" unless company.users.where("email_address LIKE ?", "manager-planner-browser-%@example.test").exists?
  proposal = company.route_optimization_proposals.order(:id).last!
  client = Object.new
  client.define_singleton_method(:table) do |points|
    size = points.size
    matrix = Array.new(size) { |i| Array.new(size) { |j| i == j ? 0 : 180 } }
    { durations: matrix, distances: matrix.map { |row| row.map { |seconds| seconds * 8 } } }
  end
  client.define_singleton_method(:route) { |points| { "geometry" => { "type" => "LineString", "coordinates" => points } } }
  result = RouteOptimization::Problem.new(proposal.delivery_run, settings: proposal.settings).calculate(client: client)
  proposal.update!(status: "ready", error_message: nil, result: result)
elsif action == "fail_calculation"
  company = Company.find(identifier)
  raise "Unexpected fixture tenant" unless company.users.where("email_address LIKE ?", "manager-planner-browser-%@example.test").exists?
  company.route_optimization_proposals.order(:id).last!.update!(status: "failed", error_message: "OSRM sin conexión")
elsif action == "inspect"
  company = Company.find(identifier)
  raise "Unexpected fixture tenant" unless company.users.where("email_address LIKE ?", "manager-planner-browser-%@example.test").exists?
  puts({ runs: company.delivery_runs.map { |run| { id: run.id, status: run.status, orders: run.delivery_orders.count, visits: run.visits.count, driver_id: run.driver_id, stop_names: run.visits.pluck(:customer_name), proposal_status: run.route_optimization_proposals.order(:id).last&.status } } }.to_json)
elsif action == "cleanup"
  company = Company.find(identifier)
  raise "Unexpected fixture tenant" unless company.users.where("email_address LIKE ?", "manager-planner-browser-%@example.test").exists?
  [ RoutePublication, RoutingCacheEntry, RouteOptimizationProposal, IncidentCause, DeliveryStatusEvent, DeliveryItem, DeliveryOrderItem, DeliveryOrder, Visit, DeliveryRun ].each { |model| model.where(company: company).delete_all }
  Session.where(user_id: company.users.select(:id)).delete_all
  company.customers.delete_all(:delete_all)
  User.where(company: company).delete_all
  company.destroy!
end
