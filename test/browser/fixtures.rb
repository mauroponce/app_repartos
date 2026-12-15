# Runs only via the browser test harness against local development/test data.
raise "Browser fixtures cannot run in production" if Rails.env.production?
action, identifier = ARGV
if action == "visual_weekly"
  token = "pwa-test-#{SecureRandom.hex(6)}"
  company = Company.create!(name: "Distribuidora Sur", depot_latitude: -34.7583, depot_longitude: -58.4148)
  monday = company.local_date + ((8 - company.local_date.cwday) % 7).days
  manager = company.users.create!(name: "Administración Sur", email_address: "#{token}@example.test", role: :administrator, password: "Visual-test-2026")
  [ "Camila Acosta", "Lucas Giménez", "Marcos Díaz", "Florencia Molina", "Diego Fernández" ].each_with_index do |name, index|
    company.users.create!(name: name, email_address: "#{token}-driver-#{index}@example.test", role: :driver, password: "Visual-test-2026")
  end
  [ "Agua mineral", "Gaseosa", "Harina", "Leche", "Pan de campo" ].each_with_index do |name, index|
    company.products.create!(name: name, unit: index == 2 ? "bag" : "box")
  end
  rows = [
    [ "Almacén San José", "Maipú 380", "Banfield", -34.7437, -58.3901, "morning", "visit" ],
    [ "Autoservicio del Barrio", "Alsina 420", "Banfield", -34.7496, -58.3962, "preferred", "fixed" ],
    [ "Panadería San Martín", "French 215", "Banfield", -34.7433, -58.4027, "window", "fixed" ],
    [ "Kiosco Central", "Vergara 1415", "Banfield", -34.7410, -58.3967, "none", "visit" ],
    [ "Casa del Sur", "Av. Hipólito Yrigoyen 8560", "Lomas de Zamora", -34.7585, -58.4076, "preferred", "fixed" ],
    [ "Mercado Las Heras", "Laprida 302", "Lomas de Zamora", -34.7603, -58.4034, "morning", "visit" ],
    [ "Almacén Sol", "Italia 130", "Lomas de Zamora", -34.7594, -58.3982, "none", "fixed" ],
    [ "Café Oliva", "Colombres 256", "Lomas de Zamora", -34.7645, -58.4058, "window", "visit" ],
    [ "Lima Market", "Meeks 1350", "Temperley", -34.7743, -58.4024, "preferred", "fixed" ],
    [ "Panadería La Espiga", "Av. Almirante Brown 780", "Temperley", -34.7747, -58.3918, "window", "fixed" ],
    [ "Distribuidora Paz", "Gral. Paz 212", "Temperley", -34.7816, -58.3999, "afternoon", "visit" ],
    [ "El Buen Pan", "Eva Perón 740", "Temperley", -34.778, -58.3844, "none", "visit" ],
    [ "La Esquina", "Av. Espora 750", "Adrogué", -34.7976, -58.3906, "morning", "visit" ],
    [ "Almacén Sol", "Alsina 116", "Banfield", -34.7465, -58.398, "preferred", "fixed" ],
    [ "Despensa Roma", "Meeks 726", "Temperley", -34.7704, -58.4005, "window", "fixed" ],
    [ "Bazar Luz", "Belgrano 148", "Banfield", -34.7509, -58.399, "none", "order" ],
    [ "Mercado Álvarez", "Mitre 701", "Adrogué", -34.796, -58.3854, "none", "order" ]
  ]
  rows.each_with_index do |(name, address, city, latitude, longitude, mode, kind), index|
    customer = company.customers.create!(name: name, address: address, city: city, latitude: latitude, longitude: longitude,
      location_verification: "manual", external_code: "C-#{101 + index}")
    next if kind == "order"
    rule = ->(choice, at = "10:30", from = "07:00", to = "10:00") { { "selected" => "1", "mode" => choice, "at" => at, "from" => from, "to" => to } }
    days = {}
    days["1"] = rule.call(mode, index == 4 ? "11:15" : "10:30", index == 7 ? "11:00" : "07:00", index == 7 ? "13:00" : "10:00") if index < 12
    days["3"] = rule.call("morning") if [ 0, 3, 12 ].include?(index)
    days["4"] = rule.call("preferred") if [ 13, 5 ].include?(index)
    days["5"] = rule.call("window", "10:30", "18:00", "20:00") if [ 14, 10 ].include?(index)
    days["2"] = rule.call("morning") if [ 6, 7 ].include?(index)
    items = if kind == "fixed"
      product_name = index == 9 ? "Harina" : [ "Agua mineral", "Gaseosa", "Harina", "Leche" ][index % 4]
      { "0" => { "description" => product_name, "quantity" => (index == 9 ? 6 : 2 + index % 5).to_s, "unit" => (index == 9 ? "bag" : "box") } }
    else
      {}
    end
    CustomerWeeklySettings.new(company: company, customer: customer,
      data: { "kind" => kind == "fixed" ? "visit" : kind, "days" => days }).apply!
    if kind == "fixed"
      customer.delivery_schedules.active.each do |schedule|
        schedule.update!(operation_kind: "pedido_semanal")
        items.each_value.with_index do |item, position|
          schedule.delivery_schedule_items.create!(company: company, description: item.fetch("description"),
            quantity: item.fetch("quantity"), unit: item.fetch("unit"), position: position)
        end
      end
    end
  end
  { 0 => 12, 1 => 2, 2 => 3, 3 => 2, 4 => 2 }.each do |offset, count|
    date = monday + offset.days
    generated = DeliveryOrderGenerator.call(company: company, date: date)
    raise "Wrong reference count #{date}: #{generated.size} != #{count}" unless generated.size == count
  end
  puts({ company_id: company.id, email: manager.email_address, password: "Visual-test-2026", date: monday.iso8601, customers: company.customers.count, drivers: company.users.driver.count,
    driver_email: company.users.driver.find_by!(name: "Camila Acosta").email_address }.to_json)
elsif action == "visual_scale"
  token = "pwa-test-#{SecureRandom.hex(6)}"
  company = Company.create!(name: "Distribuidora de prueba 60", depot_latitude: -34.7583, depot_longitude: -58.4148)
  date = company.local_date
  manager = company.users.create!(name: "Administración", email_address: "#{token}@example.test", role: :administrator, password: "Visual-test-2026")
  5.times do |index|
    driver = company.users.create!(name: "Repartidor #{index + 1}", email_address: "#{token}-driver-#{index}@example.test", role: :driver, password: "Visual-test-2026")
    vehicle = company.vehicles.create!(name: "Camioneta #{index + 1}", kind: "van", status: "active")
    driver.update!(usual_vehicle: vehicle)
  end
  60.times do |index|
    customer = company.customers.create!(name: "Comercio #{format('%02d', index + 1)}", address: "Calle #{index + 100}", city: "Banfield",
      latitude: -34.74 - (index / 10) * 0.006, longitude: -58.39 - (index % 10) * 0.004, location_verification: "manual")
    company.delivery_orders.create!(customer: customer, scheduled_date: date, operation_kind: "delivery",
      delivery_order_items_attributes: [ { description: "Caja de prueba", unit: "box", quantity: 1 } ])
  end
  puts({ company_id: company.id, email: manager.email_address, password: "Visual-test-2026", date: date.iso8601 }.to_json)
elsif action == "visual_weekly_inspect"
  company = Company.find(identifier)
  puts({ runs: company.delivery_runs.order(:scheduled_date, :id).map { |run| { id: run.id, date: run.scheduled_date.iso8601, status: run.status,
    order_ids: run.visits.order(:position, :id).flat_map { |visit| visit.delivery_orders.order(:id).pluck(:id) }, visit_ids: run.visits.order(:position, :id).pluck(:id) } } }.to_json)
elsif action == "visual_weekly_concurrent"
  company = Company.find(identifier)
  date = company.local_date + ((8 - company.local_date.cwday) % 7).days
  3.times.map { Thread.new { ActiveRecord::Base.connection_pool.with_connection { WeeklyRouteGenerator.call(company: Company.find(identifier), date: date) } } }.each(&:value)
  puts({ runs: company.delivery_runs.joins(:weekly_route_template).where(scheduled_date: date).count }.to_json)
elsif action == "visual_empty"
  token = "pwa-test-#{SecureRandom.hex(6)}"
  company = Company.create!(name: "Distribuidora Sur")
  manager = company.users.create!(name: "Administración Sur", email_address: "#{token}@example.test", role: :administrator, password: "Visual-test-2026")
  puts({ company_id: company.id, email: manager.email_address, password: "Visual-test-2026", date: "2026-12-14" }.to_json)
elsif action == "create"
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
  puts({ company_id: company.id, customer_id: customer.id, user_id: driver.id, email: driver.email_address, password: "Offline-test-2026", run_id: run.id,
    visit_ids: run.visits.pluck(:id), item_ids: run.visits.map { |visit| visit.delivery_items.first.id } }.to_json)
elsif action == "quick_customer"
  company = Company.find(identifier)
  customer = company.customers.create!(name: "Día", address: "Bynnon 1600", city: "Adrogué")
  company.delivery_schedules.create!(customer: customer, weekday: company.local_date.cwday,
    starts_on: company.local_date - 7, operation_kind: "visita_semanal", time_preference: "preferred", preferred_time: "10:30")
  puts({ customer_id: customer.id }.to_json)
elsif action == "quick_review"
  company = Company.find(identifier)
  raise "Unexpected fixture tenant" unless company.users.where("email_address LIKE ?", "pwa-test-%@example.test").exists?
  date = company.local_date + 1
  punctual = company.customers.create!(name: "Pedido puntual revisión", address: "Mitre 151", city: "Adrogué")
  weekly = company.customers.create!(name: "Pedido semanal revisión", address: "Mitre 152", city: "Adrogué")
  order = company.delivery_orders.create!(customer: punctual, scheduled_date: date, operation_kind: "delivery",
    notes: "Ingresar por el portón", delivery_order_items_attributes: [
      { description: "Agua", unit: "box", quantity: 3 }, { description: "Leche", unit: "box", quantity: 2 } ])
  schedule = company.delivery_schedules.create!(customer: weekly, weekday: date.cwday, starts_on: date,
    operation_kind: "pedido_semanal", notes: "Ingresar por el portón")
  schedule.delivery_schedule_items.create!(company: company, description: "Agua", unit: "box", quantity: 3)
  schedule.delivery_schedule_items.create!(company: company, description: "Leche", unit: "box", quantity: 2)
  puts({ date: date.iso8601, punctual_id: punctual.id, weekly_id: weekly.id, order_id: order.id, schedule_id: schedule.id }.to_json)
elsif action == "quick_review_inspect"
  company = Company.find(identifier)
  raise "Unexpected fixture tenant" unless company.users.where("email_address LIKE ?", "pwa-test-%@example.test").exists?
  orders = company.delivery_orders.joins(:customer).where(customers: { name: [ "Pedido puntual revisión", "Pedido semanal revisión" ] }).order(:id)
  schedule = company.delivery_schedules.joins(:customer).find_by(customers: { name: "Pedido semanal revisión" })
  puts({ orders: orders.map { |order| { customer: order.customer.name, kind: order.operation_kind, notes: order.notes,
    items: order.delivery_order_items.map { |item| [ item.description, item.quantity.to_i ] } } },
    template_items: schedule.delivery_schedule_items.map { |item| [ item.description, item.quantity.to_i ] } }.to_json)
elsif action == "quick_switch"
  company = Company.find(identifier)
  raise "Unexpected fixture tenant" unless company.users.where("email_address LIKE ?", "pwa-test-%@example.test").exists?
  date = company.local_date + 1
  first = company.customers.create!(name: "Cliente A revisión", address: "Mitre 301", city: "Adrogué")
  second = company.customers.create!(name: "Cliente B asignado", address: "Mitre 302", city: "Adrogué")
  free = company.customers.create!(name: "Cliente C libre", address: "Mitre 303", city: "Adrogué")
  first_order = company.delivery_orders.create!(customer: first, scheduled_date: date, operation_kind: "delivery",
    notes: "Ingresar por el portón", delivery_order_items_attributes: [
      { description: "Agua", unit: "box", quantity: 3 }, { description: "Leche", unit: "box", quantity: 2 } ])
  assigned = company.delivery_orders.create!(customer: second, scheduled_date: date, operation_kind: "visit", load_units: 0)
  driver = company.users.active.driver.first
  run = company.delivery_runs.create!(name: "Ruta asignada de B", scheduled_date: date, status: :draft, driver: driver)
  DeliveryRunPlanner.call(company: company, delivery_run: run, order_ids: [ assigned.id ])
  puts({ date: date.iso8601, next_date: (date + 1).iso8601, another_date: (date + 2).iso8601,
    first_id: first.id, second_id: second.id, free_id: free.id, first_order_id: first_order.id }.to_json)
elsif action == "quick_switch_inspect"
  company = Company.find(identifier)
  raise "Unexpected fixture tenant" unless company.users.where("email_address LIKE ?", "pwa-test-%@example.test").exists?
  orders = company.delivery_orders.joins(:customer).where(customers: { name: [ "Cliente A revisión", "Cliente B asignado", "Cliente C libre" ] }).order(:id)
  puts({ orders: orders.map { |order| { customer: order.customer.name, date: order.scheduled_date.iso8601,
    kind: order.operation_kind, notes: order.notes, items: order.delivery_order_items.map { |item| [ item.description, item.quantity.to_i ] } } } }.to_json)
elsif action == "weekly_omit_choice"
  token = "pwa-test-#{SecureRandom.hex(6)}"
  company = Company.create!(name: "Omisión puntual elegida")
  manager = company.users.create!(name: "Administración", email_address: "#{token}@example.test", role: :administrator, password: "Visual-test-2026")
  driver = company.users.create!(name: "Camila", email_address: "#{token}-driver@example.test", role: :driver, password: "Visual-test-2026")
  date = company.local_date + ((8 - company.local_date.cwday) % 7).days
  customers = [ "Visita A guardada", "Visita B libre" ].map.with_index do |name, index|
    company.customers.create!(name: name, address: "Mitre #{401 + index}", city: "Adrogué")
  end
  schedules = customers.map do |customer|
    company.delivery_schedules.create!(customer: customer, weekday: date.cwday, starts_on: date, operation_kind: "visita_semanal")
  end
  orders = DeliveryOrderGenerator.call(company: company, date: date).index_by(&:delivery_schedule_id)
  run = company.delivery_runs.create!(name: "Ruta puntual de Camila", scheduled_date: date, status: :draft, driver: driver,
    planning_departure: "08:30", routing_origin: "open", routing_return_to_depot: false)
  DeliveryRunPlanner.call(company: company, delivery_run: run, order_ids: [ orders.fetch(schedules.first.id).id ])
  puts({ company_id: company.id, email: manager.email_address, password: "Visual-test-2026", date: date.iso8601,
    run_id: run.id, driver_id: driver.id, first_id: orders.fetch(schedules.first.id).id, second_id: orders.fetch(schedules.last.id).id }.to_json)
elsif action == "weekly_omit_choice_inspect"
  company = Company.find(identifier)
  raise "Unexpected fixture tenant" unless company.users.where("email_address LIKE ?", "pwa-test-%@example.test").exists?
  runs = company.delivery_runs.order(:id).map { |run| { id: run.id, status: run.status, date: run.scheduled_date.iso8601,
    weekly: run.weekly_route_template_id.present?, driver_id: run.driver_id, departure: run.planning_departure,
    origin: run.routing_origin, order_ids: run.delivery_orders.pluck(:id) } }
  puts({ runs: runs, templates: company.weekly_route_templates.count,
    exceptions: company.delivery_schedule_exceptions.count }.to_json)
elsif action == "weekly_omit_concurrent"
  token = "pwa-test-#{SecureRandom.hex(6)}"
  company = Company.create!(name: "Omisión concurrente")
  manager = company.users.create!(name: "Administración", email_address: "#{token}@example.test", role: :administrator, password: "Visual-test-2026")
  driver = company.users.create!(name: "Camila", email_address: "#{token}-driver@example.test", role: :driver, password: "Visual-test-2026")
  date = company.local_date + 1
  customer = company.customers.create!(name: "Parada compartida", address: "Mitre 900", city: "Adrogué")
  schedule = company.delivery_schedules.create!(customer: customer, weekday: date.cwday, starts_on: date, operation_kind: "visita_semanal")
  weekly = DeliveryOrderGenerator.call(company: company, date: date).find { |order| order.delivery_schedule_id == schedule.id }
  punctual = company.delivery_orders.create!(customer: customer, scheduled_date: date, operation_kind: "delivery",
    delivery_order_items_attributes: [ { description: "Caja", unit: "box", quantity: 1 } ])
  run = company.delivery_runs.create!(name: "Ruta de Camila", scheduled_date: date, status: :draft, driver: driver)
  DeliveryRunPlanner.call(company: company, delivery_run: run, order_ids: [ weekly.id, punctual.id ])
  puts({ company_id: company.id, email: manager.email_address, password: "Visual-test-2026", date: date.iso8601,
    run_id: run.id, weekly_id: weekly.id, punctual_id: punctual.id, schedule_id: schedule.id }.to_json)
elsif action == "weekly_omit_free"
  token = "pwa-test-#{SecureRandom.hex(6)}"
  company = Company.create!(name: "Omisión libre concurrente")
  manager = company.users.create!(name: "Administración", email_address: "#{token}@example.test", role: :administrator, password: "Visual-test-2026")
  company.users.create!(name: "Camila", email_address: "#{token}-driver@example.test", role: :driver, password: "Visual-test-2026")
  date = company.local_date + 1
  customer = company.customers.create!(name: "Visita libre", address: "Mitre 901", city: "Adrogué")
  schedule = company.delivery_schedules.create!(customer: customer, weekday: date.cwday, starts_on: date, operation_kind: "visita_semanal")
  order = DeliveryOrderGenerator.call(company: company, date: date).find { |row| row.delivery_schedule_id == schedule.id }
  puts({ company_id: company.id, email: manager.email_address, password: "Visual-test-2026", date: date.iso8601,
    weekly_id: order.id }.to_json)
elsif action == "weekly_omit_inspect"
  company = Company.find(identifier)
  raise "Unexpected fixture tenant" unless company.users.where("email_address LIKE ?", "pwa-test-%@example.test").exists?
  weekly = company.delivery_orders.where.not(delivery_schedule_id: nil).order(:id).last
  punctual = company.delivery_orders.where(delivery_schedule_id: nil).order(:id).last
  puts({ weekly_status: weekly.status, weekly_run_id: weekly.visit&.delivery_run_id,
    punctual_status: punctual.status, punctual_run_id: punctual.visit&.delivery_run_id,
    run_status: weekly.visit&.delivery_run&.status, exceptions: company.delivery_schedule_exceptions.count }.to_json)
elsif action == "weekly_omit_free_inspect"
  company = Company.find(identifier)
  raise "Unexpected fixture tenant" unless company.users.where("email_address LIKE ?", "pwa-test-%@example.test").exists?
  order = company.delivery_orders.where.not(delivery_schedule_id: nil).sole
  puts({ order_status: order.status, run_id: order.visit&.delivery_run_id,
    run_status: order.visit&.delivery_run&.status, exceptions: company.delivery_schedule_exceptions.count }.to_json)
elsif action == "visual_reference"
  token = "pwa-test-#{SecureRandom.hex(6)}"
  company = Company.create!(name: "Distribuidora Sur", depot_latitude: -34.8, depot_longitude: -58.4)
  manager = company.users.create!(name: "Administración Sur", email_address: "#{token}@example.test", role: :administrator, password: "Visual-test-2026")
  drivers = [ "Juan Rodríguez", "Camila Fernández", "Martín López" ].each_with_index.map do |name, index|
    company.users.create!(name: name, email_address: "#{token}-driver-#{index}@example.test", role: :driver, password: "Visual-test-2026")
  end
  locations = [ [ -34.801, -58.388 ], [ -34.785, -58.405 ], [ -34.794, -58.355 ], [ -34.822, -58.389 ],
    [ -34.809, -58.432 ], [ -34.832, -58.375 ], [ -34.776, -58.368 ], [ -34.818, -58.35 ],
    [ -34.794, -58.445 ], [ -34.836, -58.417 ], [ -34.768, -58.428 ], [ -34.841, -58.345 ] ]
  names = [ "Farmacia Central", "Mercado Sur", "Almacén Los Pinos", "Autoservicio López",
    "Panadería Roma", "Mini Mercado Sol", "Kiosco Belgrano", "Despensa Central",
    "Almacén La Unión", "Comercio Norte", "La Posta", "Casa Gómez" ]
  today_orders = names.each_with_index.map do |name, index|
    customer = company.customers.create!(name: name, address: "Calle de prueba #{index + 1}", city: index.even? ? "Adrogué" : "Burzaco",
      latitude: locations[index][0], longitude: locations[index][1], location_verification: "manual")
    company.delivery_orders.create!(customer: customer, scheduled_date: company.local_date, window_start: "00:00", window_end: "23:59",
      delivery_order_items_attributes: [ { description: "Caja", unit: "box", quantity: index + 2 } ])
  end
  today_runs = 3.times.map do |index|
    run = company.delivery_runs.new(name: "Zona #{index + 1}", scheduled_date: company.local_date, driver: drivers[index], status: :assigned)
    DeliveryRunPlanner.call(company: company, delivery_run: run, order_ids: today_orders.slice(index * 4, 4).map(&:id))
    run
  end
  [ 0, 1, 4, 5, 6, 8, 9, 10, 11 ].each do |index|
    order = today_orders[index].reload
    visit = order.visit
    if index == 1
      DriverVisitRecorder.call(user: drivers[0], visit_id: visit.id, attributes: { status: "closed", failure_reason: "closed", notes: "Local cerrado" })
    else
      item = visit.delivery_items.first
      DriverVisitRecorder.call(user: drivers[index / 4], visit_id: visit.id,
        attributes: { status: "completed", items: [ { id: item.id, delivered_quantity: item.planned_quantity } ] })
    end
  end
  tomorrow = company.local_date + 1
  tomorrow_names = [ "Autoservicio Mitre", "Panadería Roma", "Minimercado Sol", "Despensa Central", "Almacén La Unión",
    "Comercio Oeste", "Kiosco Estación", "La Esquina", "Mercado del Parque", "Depósito Norte" ]
  tomorrow_orders = tomorrow_names.each_with_index.map do |name, index|
    customer = company.customers.create!(name: name, address: "Destino de prueba #{index + 1}", city: index.even? ? "Adrogué" : "Temperley",
      latitude: -34.79 - index * 0.004, longitude: -58.39 + index * 0.005, location_verification: "manual")
    company.delivery_orders.create!(customer: customer, scheduled_date: tomorrow,
      window_start: "08:00", window_end: "17:00", delivery_order_items_attributes: [ { description: "Caja", unit: "box", quantity: [ 8, 3, 12, 6, 5, 5, 7, 4, 6, 7 ][index] } ])
  end
  [ [ 5, 6 ], [ 7, 8, 9 ] ].each_with_index do |indices, index|
    run = company.delivery_runs.new(name: drivers[index].name, scheduled_date: tomorrow, driver: drivers[index], status: :draft)
    DeliveryRunPlanner.call(company: company, delivery_run: run, order_ids: indices.map { |item| tomorrow_orders[item].id })
  end
  puts({ company_id: company.id, email: manager.email_address, password: "Visual-test-2026", today: company.local_date.iso8601,
    tomorrow: tomorrow.iso8601, run_ids: today_runs.map(&:id), incident_order_id: today_orders[1].id }.to_json)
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
elsif action == "quick_customer_picker"
  company = Company.find(identifier)
  raise "Unexpected fixture tenant" unless company.users.where("email_address LIKE ?", "pwa-test-%@example.test").exists?
  35.times do |index|
    company.customers.create!(name: "Almacén #{format('%02d', index)}", address: "Calle #{index + 1}", city: "Adrogué")
  end
  selected = company.customers.create!(name: "Autoservicio del Barrio", address: "Alsina 420", city: "Banfield")
  company.customers.create!(name: "Autoservicio del Barrio", address: "Alsina 421", city: "Banfield")
  company.customers.create!(name: "Almacén inactivo", address: "Alsina 99", city: "Banfield", status: :inactive)
  puts({ selected_id: selected.id }.to_json)
elsif action == "quick_customer_orders"
  company = Company.find(identifier)
  raise "Unexpected fixture tenant" unless company.users.where("email_address LIKE ?", "pwa-test-%@example.test").exists?
  puts({ customer_ids: company.delivery_orders.order(:id).pluck(:customer_id) }.to_json)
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
  incident_index = company.incidents.count
  customer = company.customers.create!(name: "Mercado Sur", address: "Mitre 321", city: "Adrogué",
    latitude: -34.8 - incident_index * 0.1, longitude: -58.4, location_verification: "manual")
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
elsif action == "planning_last_draft"
  company = Company.find(identifier)
  raise "Unexpected fixture tenant" unless company.users.where("email_address LIKE ?", "pwa-test-%@example.test").exists?
  customer = company.customers.create!(name: "Última entrega", address: "Mitre 450", city: "Adrogué",
    latitude: -34.81, longitude: -58.37, location_verification: "manual")
  order = company.delivery_orders.create!(customer: customer, scheduled_date: company.local_date,
    delivery_order_items_attributes: [ { description: "Caja", unit: "box", quantity: 1 } ])
  run = company.delivery_runs.new(name: "Último borrador", scheduled_date: company.local_date, status: :draft)
  DeliveryRunPlanner.call(company: company, delivery_run: run, order_ids: [ order.id ])
  puts({ run_id: run.id, date: company.local_date.iso8601 }.to_json)
elsif action == "planning_filtered_group"
  company = Company.find(identifier)
  raise "Unexpected fixture tenant" unless company.users.where("email_address LIKE ?", "pwa-test-%@example.test").exists?
  customer = company.customers.create!(name: "Punto compartido", address: "Mitre 450", city: "Adrogué",
    latitude: -34.81, longitude: -58.37, location_verification: "manual")
  orders = [ [ "08:00", "11:00" ], [ "15:00", "18:00" ] ].map do |start_time, end_time|
    company.delivery_orders.create!(customer: customer, scheduled_date: company.local_date,
      window_start: start_time, window_end: end_time,
      delivery_order_items_attributes: [ { description: "Caja", unit: "box", quantity: 1 } ])
  end
  puts({ order_ids: orders.map(&:id), date: company.local_date.iso8601 }.to_json)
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
  driver = company.users.create!(name: "Repartidor visita rápida", email_address: "quick-visit-#{company.id}@example.test",
    role: :driver, password: "Offline-test-2026")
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
  fourth = company.users.create!(name: "Fourth Driver", email_address: "driver4-#{company.id}@example.test", role: :driver, password: "Offline-test-2026")
  30.times do |index|
    row, column = index.divmod(6)
    customer = company.customers.create!(name: "Comercio #{index + 1}", address: "Punto de prueba #{index + 1}", city: "Adrogué",
      latitude: -34.79 - row * 0.002, longitude: -58.34 - column * 0.002, location_verification: "manual")
    company.delivery_orders.create!(customer: customer, scheduled_date: date, window_start: "08:00", window_end: "18:00",
      delivery_order_items_attributes: [ { description: "Caja", unit: "box", quantity: 2 } ])
  end
  puts({ date: date.iso8601, third_driver_id: third.id, third_driver_email: third.email_address,
    fourth_driver_id: fourth.id, fourth_driver_email: fourth.email_address }.to_json)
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
elsif action == "operations_map_update"
  company = Company.find(identifier)
  raise "Unexpected fixture tenant" unless company.users.where("email_address LIKE ?", "pwa-test-%@example.test").exists?
  run = company.delivery_runs.find_by!(name: "Mapa 1")
  run.update!(name: "Mapa 1 actualizado")
  puts({ run_id: run.id, name: run.name }.to_json)
elsif action == "operations_map_far"
  company = Company.find(identifier)
  raise "Unexpected fixture tenant" unless company.users.where("email_address LIKE ?", "pwa-test-%@example.test").exists?
  run = company.delivery_runs.find_by!(name: "Mapa 2")
  run.visits.includes(:customer).each_with_index do |visit, index|
    visit.customer.update!(latitude: -35.5 - index * 0.0005, longitude: -57.9)
  end
  puts({ run_id: run.id }.to_json)
elsif action == "operations_unlocated_route"
  company = Company.find(identifier)
  raise "Unexpected fixture tenant" unless company.users.where("email_address LIKE ?", "pwa-test-%@example.test").exists?
  company.update!(depot_latitude: -34.8, depot_longitude: -58.4)
  driver = company.users.active.driver.first
  runs = [ [ "Sin puntos", false ], [ "Puntos parciales", true ] ].map do |name, partial|
    orders = 2.times.map do |index|
      customer = company.customers.create!(name: "#{name} #{index + 1}", address: "Mitre #{500 + index}", city: "Adrogué",
        latitude: partial && index.zero? ? -34.82 : nil, longitude: partial && index.zero? ? -58.38 : nil,
        location_verification: partial && index.zero? ? "manual" : "legacy")
      company.delivery_orders.create!(customer: customer, scheduled_date: company.local_date,
        delivery_order_items_attributes: [ { description: "Caja", unit: "box", quantity: 1 } ])
    end
    run = company.delivery_runs.new(name: name, scheduled_date: company.local_date, status: :assigned, driver: driver)
    DeliveryRunPlanner.call(company: company, delivery_run: run, order_ids: orders.map(&:id))
    run.id
  end
  puts({ run_ids: runs, date: company.local_date.iso8601 }.to_json)
elsif action == "operations_unlocated_gps"
  company = Company.find(identifier)
  raise "Unexpected fixture tenant" unless company.users.where("email_address LIKE ?", "pwa-test-%@example.test").exists?
  driver = company.users.active.driver.first
  driver.update!(location_sharing_enabled: true, location_consent_id: SecureRandom.uuid, location_activated_at: Time.current)
  company.driver_locations.create!(user: driver, latitude: -34.9, longitude: -58.5, accuracy: 15, captured_at: Time.current)
  puts({ driver_id: driver.id, latitude: -34.9, longitude: -58.5 }.to_json)
elsif action == "operations_long_route"
  company = Company.find(identifier)
  raise "Unexpected fixture tenant" unless company.users.where("email_address LIKE ?", "pwa-test-%@example.test").exists?
  driver = company.users.active.driver.first
  run = company.delivery_runs.create!(name: "Cuarenta paradas", scheduled_date: company.local_date, driver: driver, status: :assigned)
  40.times do |index|
    customer = company.customers.create!(name: "Larga #{index + 1}", address: "Calle #{index + 1}", city: "Adrogué",
      latitude: -34.80 - index * 0.0003, longitude: -58.39 - index * 0.0002, location_verification: "manual")
    run.visits.create!(company: company, customer: customer, position: index + 1,
      customer_name: customer.name, customer_address: "#{customer.address}, #{customer.city}")
  end
  puts({ run_id: run.id, date: company.local_date.iso8601 }.to_json)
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
  company = Company.find_by(id: identifier)
  unless company
    puts({ cleanup: "already removed" }.to_json)
    exit
  end
  raise "Unexpected fixture tenant" unless company.users.where("email_address LIKE ?", "pwa-test-%@example.test").exists?
  company.incident_photos.each { |photo| photo.file.purge }
  company.delivery_evidences.each { |evidence| evidence.file.purge; evidence.destroy! }
  company.users.update_all(usual_vehicle_id: nil)
  [ RoutePublication, RoutingCacheEntry, RouteOptimizationProposal, ManualRouteCalculation, IncidentPhoto, InternalNotice, WorkflowEvent, WorkflowCommand, WorkflowTask, Incident, IncidentCause, DeliveryStatusEvent, DeliveryDispatchChange, DeliveryRunDriverChange, DeliveryRunVehicleChange, DriverProfileLinkEvent, DriverLocation, DriverSyncOperation, DeliveryItem, DeliveryOrderItem, DeliveryOrder, Visit, DeliveryRun, WeeklyRouteMember, WeeklyRouteException, WeeklyRouteTemplate, VehicleUnavailability, DriverWorkPeriod, Vehicle, DeliveryScheduleException, DeliveryScheduleItem, DeliverySchedule ].each { |model| model.where(company: company).delete_all }
  DriverProfile.where(company: company).delete_all
  Session.where(user_id: company.users.select(:id)).delete_all
  company.customers.delete_all(:delete_all)
  Product.where(company: company).delete_all
  company.update!(primary_administrator: nil) if company.primary_administrator_id?
  User.where(company: company).delete_all
  company.reload.destroy!
end
