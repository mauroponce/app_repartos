# Runs only via the browser test harness against local development/test data.
raise "Browser fixtures cannot run in production" if Rails.env.production?
action, identifier = ARGV
if action == "create"
  token = "pwa-test-#{SecureRandom.hex(6)}"
  company = Company.create!(name: "PWA Browser Test")
  driver = company.users.create!(name: "Offline Test Driver", email_address: "#{token}@example.test", role: :driver, password: "Offline-test-2026")
  customer = company.customers.create!(name: "Offline Test Customer", phone: "1234", address: "Mitre 123", city: "Adrogué")
  run = company.delivery_runs.new(name: "Prueba PWA offline", scheduled_date: company.local_date, driver: driver, status: :assigned)
  orders = 3.times.map do |index|
    company.delivery_orders.create!(customer: customer, scheduled_date: company.local_date, preferred_time: "#{9 + index}:00",
      delivery_order_items_attributes: [ { description: "Pan #{index}", unit: "pack", quantity: 20 } ])
  end
  DeliveryRunPlanner.call(company: company, delivery_run: run, order_ids: orders.map(&:id))
  puts({ company_id: company.id, user_id: driver.id, email: driver.email_address, password: "Offline-test-2026", run_id: run.id,
    visit_ids: run.visits.pluck(:id), item_ids: run.visits.map { |visit| visit.delivery_items.first.id } }.to_json)
elsif action == "operations"
  company = Company.find(identifier)
  raise "Unexpected fixture tenant" unless company.users.where("email_address LIKE ?", "pwa-test-%@example.test").exists?
  manager = company.users.create!(name: "Dispatch Manager", email_address: "manager-#{company.id}@example.test", role: :administrator, password: "Offline-test-2026")
  driver = company.users.create!(name: "Second Driver", email_address: "driver2-#{company.id}@example.test", role: :driver, password: "Offline-test-2026")
  vehicle = company.vehicles.create!(name: "Unidad de prueba", license_plate: "TEST#{company.id}", kind: "van", status: "active")
  target = company.delivery_runs.create!(name: "Ruta de refuerzo", scheduled_date: company.local_date, driver: driver, status: :assigned)
  puts({ manager_email: manager.email_address, replacement_email: driver.email_address, replacement_id: driver.id,
    target_run_id: target.id, vehicle_id: vehicle.id, order_ids: company.delivery_orders.order(:id).pluck(:id), date: company.local_date }.to_json)
elsif action == "customer_directory"
  company = Company.find(identifier)
  raise "Unexpected fixture tenant" unless company.users.where("email_address LIKE ?", "pwa-test-%@example.test").exists?
  now = Time.current
  Customer.insert_all!((1..40).map do |index|
    { company_id: company.id, name: "Comercio #{format('%02d', index)}", address: "Calle #{index}", city: "Adrogué",
      status: "active", created_at: now, updated_at: now }
  end)
elsif action == "admin_directories"
  company = Company.find(identifier)
  raise "Unexpected fixture tenant" unless company.users.where("email_address LIKE ?", "pwa-test-%@example.test").exists?
  now = Time.current
  password_digest = BCrypt::Password.create("Offline-test-2026")
  User.insert_all!((1..40).map do |index|
    { company_id: company.id, name: "Chofer #{format('%02d', index)}", role: "driver", status: "active",
      email_address: "directory-#{company.id}-#{index}@example.test", password_digest: password_digest,
      created_at: now, updated_at: now }
  end)
  Product.insert_all!((1..40).map do |index|
    { company_id: company.id, name: "Artículo #{format('%02d', index)}", name_key: "articulo #{format('%02d', index)}",
      sku: "DIR-#{company.id}-#{index}", unit: "kg", active: true, created_at: now, updated_at: now }
  end)
elsif action == "operations_unassigned"
  company = Company.find(identifier)
  raise "Unexpected fixture tenant" unless company.users.where("email_address LIKE ?", "pwa-test-%@example.test").exists?
  located = company.customers.create!(name: "Almacén de prueba", address: "Punto de prueba", city: "Adrogué",
    latitude: -34.8, longitude: -58.35, location_verification: "manual")
  missing = company.customers.create!(name: "Sin ubicación", address: "Calle pendiente", city: "Adrogué")
  orders = [ located, missing ].map do |customer|
    company.delivery_orders.create!(customer: customer, scheduled_date: company.local_date,
      window_start: "09:00", window_end: "12:00", notes: "Llamar antes de llegar",
      delivery_order_items_attributes: [ { description: "Caja de prueba", unit: "box", quantity: 2 } ])
  end
  puts({ order_ids: orders.map(&:id) }.to_json)
elsif action == "follow_up_incident"
  company = Company.find(identifier)
  raise "Unexpected fixture tenant" unless company.users.where("email_address LIKE ?", "pwa-test-%@example.test").exists?
  customer = company.customers.create!(name: "Mercado Sur", address: "Mitre 321", city: "Adrogué")
  order = company.delivery_orders.create!(customer: customer, scheduled_date: company.local_date,
    delivery_order_items_attributes: [ { description: "Cajas", unit: "box", quantity: 9 } ])
  driver = company.users.active.driver.order(:id).first
  run = company.delivery_runs.new(name: "Zona sur · #{driver.name}", scheduled_date: company.local_date, status: :assigned, driver: driver)
  DeliveryRunPlanner.call(company: company, delivery_run: run, order_ids: [ order.id ])
  DriverVisitRecorder.call(user: driver, visit_id: order.reload.visit_id, attributes: { status: "closed", failure_reason: "closed", notes: "Local cerrado" })
  puts({ run_id: run.id, order_id: order.id, visit_id: order.visit_id, date: company.local_date.iso8601,
    tomorrow: (company.local_date + 1).iso8601 }.to_json)
elsif action == "operations_future"
  company = Company.find(identifier)
  raise "Unexpected fixture tenant" unless company.users.where("email_address LIKE ?", "pwa-test-%@example.test").exists?
  date = company.local_date + 1
  run = company.delivery_runs.create!(name: "Ruta de mañana", scheduled_date: date,
    driver: company.users.active.driver.order(:id).last, status: :assigned)
  puts({ run_id: run.id, date: date.iso8601 }.to_json)
elsif action == "start"
  company = Company.find(identifier)
  raise "Unexpected fixture tenant" unless company.users.where("email_address LIKE ?", "pwa-test-%@example.test").exists?
  run = company.delivery_runs.order(:id).first
  run.update!(status: :in_progress, declared_started_at: Time.current, start_received_at: Time.current)
  puts({ run_id: run.id, started_at: run.declared_started_at.iso8601 }.to_json)
elsif action == "daily_planning"
  company = Company.find(identifier)
  raise "Unexpected fixture tenant" unless company.users.where("email_address LIKE ?", "pwa-test-%@example.test").exists?
  located = company.customers.first
  located.update_columns(latitude: -34.8, longitude: -58.35, location_verification: "legacy")
  missing = company.customers.create!(name: "Sin coordenadas", address: "Calle Nueva 123", city: "Adrogué")
  orders = [ located, located, missing ].map do |customer|
    attributes = { customer: customer, scheduled_date: company.local_date,
      delivery_order_items_attributes: [ { description: "Caja", unit: "pack", quantity: 1 } ] }
    attributes.merge!(window_start: "08:00", window_end: "09:00") if customer == located
    company.delivery_orders.create!(attributes)
  end
  puts({ order_ids: orders.map(&:id), date: company.local_date }.to_json)
elsif action == "daily_concurrent"
  company = Company.find(identifier)
  raise "Unexpected fixture tenant" unless company.users.where("email_address LIKE ?", "pwa-test-%@example.test").exists?
  date = company.local_date + 1
  orders = 10.times.map do |index|
    company.delivery_orders.create!(customer: company.customers.first, scheduled_date: date,
      delivery_order_items_attributes: [ { description: "Caja #{index}", unit: "box", quantity: 1 } ])
  end
  first = company.delivery_runs.create!(name: "Primera hoja", scheduled_date: date, status: :draft)
  second = company.delivery_runs.create!(name: "Segunda hoja", scheduled_date: date, status: :draft)
  puts({ date: date.iso8601, order_ids: orders.map(&:id), first_run_id: first.id, second_run_id: second.id }.to_json)
elsif action == "quick_visit_setup"
  company = Company.find(identifier)
  raise "Unexpected fixture tenant" unless company.users.where("email_address LIKE ?", "pwa-test-%@example.test").exists?
  driver = company.users.driver.first
  result = QuickStopCreator.call(user: company.users.administrator.first, operation_id: SecureRandom.uuid,
    attributes: { customer_id: company.customers.first.id, operation_kind: "visit", scheduled_date: company.local_date.iso8601,
      destination: "new" })
  run = company.delivery_runs.find(result.fetch("run_id"))
  run.update!(driver: driver)
  RoutePublication.use_manual!(user: company.users.administrator.first, run: run,
    review_key: RoutePublication.review_key(run.reload))
  puts({ run_id: run.id, visit_id: company.delivery_orders.find(result.fetch("order_id")).visit_id,
    driver_email: driver.email_address }.to_json)
elsif action == "quick_future_draft"
  company_id, date_text = identifier.split(":", 2)
  company = Company.find(company_id)
  raise "Unexpected fixture tenant" unless company.users.where("email_address LIKE ?", "pwa-test-%@example.test").exists?
  run = company.delivery_runs.create!(name: "Borrador futuro", scheduled_date: Date.iso8601(date_text), status: :draft)
  puts({ run_id: run.id, name: run.name }.to_json)
elsif action == "quick_visit_inspect"
  company = Company.find(identifier)
  raise "Unexpected fixture tenant" unless company.users.where("email_address LIKE ?", "pwa-test-%@example.test").exists?
  order = company.delivery_orders.where(operation_kind: "visit").order(:id).last
  puts({ order_status: order.status, fulfillment: VisitOutcome.call(order.visit), visit_status: order.visit.status,
    sync_statuses: company.driver_sync_operations.where(visit_id: order.visit_id).order(:id).pluck(:status) }.to_json)
elsif action == "daily_many"
  company = Company.find(identifier)
  raise "Unexpected fixture tenant" unless company.users.where("email_address LIKE ?", "pwa-test-%@example.test").exists?
  company.update!(routing_workday_minutes: 480)
  date = company.local_date
  third = company.users.create!(name: "Third Driver", email_address: "driver3-#{company.id}@example.test", role: :driver, password: "Offline-test-2026")
  30.times do |index|
    row, column = index.divmod(6)
    customer = company.customers.create!(name: "Comercio #{index + 1}", address: "Punto de prueba #{index + 1}", city: "Adrogué",
      latitude: -34.79 - row * 0.002, longitude: -58.34 - column * 0.002, location_verification: "manual")
    company.delivery_orders.create!(customer: customer, scheduled_date: date, window_start: "08:00", window_end: "18:00",
      delivery_order_items_attributes: [ { description: "Caja", unit: "box", quantity: 2 } ])
  end
  puts({ date: date.iso8601, third_driver_id: third.id, third_driver_email: third.email_address }.to_json)
elsif action == "daily_many_calculate"
  company = Company.find(identifier)
  raise "Unexpected fixture tenant" unless company.users.where("email_address LIKE ?", "pwa-test-%@example.test").exists?
  company.update!(routing_workday_minutes: 480)
  date = company.local_date
  client = Object.new
  client.define_singleton_method(:route) do |points|
    legs = (points.size - 1).times.map { { "distance" => 1000, "duration" => 600 } }
    coordinates = points.each_cons(2).flat_map { |a, b| [ a, [ (a[0] + b[0]) / 2 + 0.0001, (a[1] + b[1]) / 2 + 0.0001 ] ] } + [ points.last ]
    { "distance" => legs.size * 1000, "duration" => legs.size * 600,
      "geometry" => { "type" => "LineString", "coordinates" => coordinates }, "legs" => legs }
  end
  company.delivery_runs.draft.where(scheduled_date: date).find_each do |run|
    result = ManualRouteCalculator.call(run: run, client: client)
    company.manual_route_calculations.find_or_initialize_by(delivery_run: run).update!(fingerprint: RouteGeometryFingerprint.for(run),
      dataset_identity: RouteOptimization::Dataset.identity, state: "ready", result: result, error_message: nil)
  end
  puts({ routes: company.delivery_runs.draft.where(scheduled_date: date).count }.to_json)
elsif action == "pwa_map"
  company = Company.find(identifier)
  raise "Unexpected fixture tenant" unless company.users.where("email_address LIKE ?", "pwa-test-%@example.test").exists?
  company.customers.first.update_columns(latitude: -34.8, longitude: -58.35, location_verification: "legacy")
  puts({ visit_ids: company.visits.order(:position).pluck(:id) }.to_json)
elsif action == "pwa_weekly_visit"
  company = Company.find(identifier)
  raise "Unexpected fixture tenant" unless company.users.where("email_address LIKE ?", "pwa-test-%@example.test").exists?
  run = company.delivery_runs.first
  visit = run.visits.create!(company: company, customer: company.customers.first, position: run.visits.maximum(:position).to_i + 1)
  puts({ visit_id: visit.id }.to_json)
elsif action == "pwa_many_stops"
  company = Company.find(identifier)
  raise "Unexpected fixture tenant" unless company.users.where("email_address LIKE ?", "pwa-test-%@example.test").exists?
  run = company.delivery_runs.first
  customer = company.customers.first
  now = Time.current
  ids = Visit.insert_all!((4..100).map do |position|
    { company_id: company.id, delivery_run_id: run.id, customer_id: customer.id, position: position,
      customer_name: "Parada #{position}", customer_address: "#{customer.address}, #{customer.city}", created_at: now, updated_at: now }
  end, returning: %w[id]).rows.flatten
  DeliveryItem.insert_all!(ids.map.with_index do |visit_id, index|
    { company_id: company.id, visit_id: visit_id, description: "Caja #{index + 4}", unit: "box", planned_quantity: 1,
      created_at: now, updated_at: now }
  end)
  puts({ run_id: run.id, total: run.visits.count }.to_json)
elsif action == "operations_map"
  company = Company.find(identifier)
  raise "Unexpected fixture tenant" unless company.users.where("email_address LIKE ?", "pwa-test-%@example.test").exists?
  ids = 2.times.map do |route_index|
    driver = company.users.create!(name: "Mapa Chofer #{route_index}", email_address: "map-#{route_index}-#{company.id}@example.test", role: :driver, password: "Offline-test-2026")
    run = company.delivery_runs.new(name: "Mapa #{route_index + 1}", scheduled_date: company.local_date, driver: driver, status: :assigned)
    run.save!
    now = Time.current
    customers = 30.times.map do |index|
      { company_id: company.id, name: "Parada #{route_index}-#{index}", address: "Calle #{index} 100", city: route_index.zero? ? "Adrogué" : "Claypole",
        latitude: -34.78 - route_index * 0.03 - index * 0.0005, longitude: -58.34 - index * 0.0005,
        location_verification: "manual", created_at: now, updated_at: now }
    end
    customer_ids = Customer.insert_all!(customers, returning: %w[id]).rows.flatten
    Visit.insert_all!(customer_ids.each_with_index.map do |customer_id, index|
      { company_id: company.id, delivery_run_id: run.id, customer_id: customer_id, position: index + 1,
        customer_name: customers[index][:name], customer_address: "#{customers[index][:address]}, #{customers[index][:city]}",
        created_at: now, updated_at: now }
    end)
    run.id
  end
  puts({ run_ids: ids, date: company.local_date }.to_json)
elsif action == "workflow_inspect"
  company = Company.find(identifier)
  raise "Unexpected fixture tenant" unless company.users.where("email_address LIKE ?", "pwa-test-%@example.test").exists?
  puts({ incidents: company.incidents.order(:id).pluck(:id, :status), tasks: company.workflow_tasks.order(:id).pluck(:id, :status, :category),
    notices: company.internal_notices.order(:id).pluck(:id, :read_at, :acknowledged_at), commands: company.workflow_commands.count,
    photos: company.incident_photos.count, visits: company.visits.order(:id).pluck(:status), events: company.workflow_events.order(:id).pluck(:action) }.to_json)
elsif action == "replan"
  company = Company.find(identifier)
  raise "Unexpected fixture tenant" unless company.users.where("email_address LIKE ?", "pwa-test-%@example.test").exists?
  orders = company.delivery_orders.order(:id).to_a
  DeliveryOrderEditor.call(order: orders[0], attributes: { delivery_order_items_attributes: [ { description: "Producto agregado", unit: "pack", quantity: 7 } ] })
  DeliveryOrderEditor.call(order: orders[1], attributes: { delivery_order_items_attributes: [ { id: orders[1].delivery_order_items.first.id, quantity: 25 } ] })
  DeliveryOrderEditor.call(order: orders[2], attributes: { delivery_order_items_attributes: [
    { id: orders[2].delivery_order_items.first.id, _destroy: true }, { description: "Producto reemplazado", unit: "pack", quantity: 9 }
  ] })
elsif action == "inspect"
  company = Company.find(identifier)
  raise "Unexpected fixture tenant" unless company.users.where("email_address LIKE ?", "pwa-test-%@example.test").exists?
  puts({ operations: company.driver_sync_operations.order(:id).pluck(:status), visits: company.visits.order(:position).pluck(:status, :confirmed_by_id),
    run_events: company.delivery_runs.order(:id).pluck(:id, :declared_started_at, :start_received_at, :declared_finished_at, :finish_received_at),
    quantities: DeliveryItem.where(company: company).order(:id).pluck(:delivered_quantity), orders: company.delivery_orders.order(:id).pluck(:status),
    evidence: company.delivery_evidences.order(:id).map { |file| { id: file.id, uuid: file.evidence_uuid, kind: file.kind, linked: file.driver_sync_operation_id.present?, attached: file.file.attached? } },
    receipts: company.visits.order(:position).pluck(:receipt_version, :failure_reason, :receiver_name, :recorded_latitude, :recorded_longitude),
    timings: company.visits.order(:position).pluck(:arrived_at, :unloading_started_at, :unloading_finished_at),
    final_events: company.delivery_status_events.where(to_status: "completed").where.not(visit_id: nil).count }.to_json)
elsif action == "revoke"
  company = Company.find(identifier)
  raise "Unexpected fixture tenant" unless company.users.where("email_address LIKE ?", "pwa-test-%@example.test").exists?
  Session.where(user_id: company.users.select(:id)).delete_all
elsif action == "cleanup"
  company = Company.find(identifier)
  raise "Unexpected fixture tenant" unless company.users.where("email_address LIKE ?", "pwa-test-%@example.test").exists?
  company.incident_photos.each { |photo| photo.file.purge }
  company.delivery_evidences.each { |evidence| evidence.file.purge; evidence.destroy! }
  [ RoutePublication, RoutingCacheEntry, RouteOptimizationProposal, ManualRouteCalculation, IncidentPhoto, InternalNotice, WorkflowEvent, WorkflowCommand, WorkflowTask, Incident, DeliveryStatusEvent, DeliveryDispatchChange, DeliveryRunDriverChange, DeliveryRunVehicleChange, DriverLocation, DriverSyncOperation, DeliveryItem, DeliveryOrderItem, DeliveryOrder, Visit, DeliveryRun, Vehicle, DeliveryScheduleException, DeliveryScheduleItem, DeliverySchedule ].each { |model| model.where(company: company).delete_all }
  Session.where(user_id: company.users.select(:id)).delete_all
  company.customers.delete_all(:delete_all)
  Product.where(company: company).delete_all
  User.where(company: company).delete_all
  company.reload.destroy!
end
