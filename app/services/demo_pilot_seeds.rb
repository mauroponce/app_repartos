# Local, disposable product scenario. All map points are explicitly synthetic;
# OSRM must still validate road coverage before any distance is displayed.
class DemoPilotSeeds
  ADMIN_EMAIL = "admin@demo-piloto.test"
  PASSWORD = "Piloto-demo-2026"
  DRIVERS = [ [ "Juan Demo", "juan@demo-piloto.test" ], [ "Camila Demo", "camila@demo-piloto.test" ],
    [ "Martín Demo", "martin@demo-piloto.test" ], [ "Lucía Demo", "lucia@demo-piloto.test" ],
    [ "Diego Demo", "diego@demo-piloto.test" ] ].freeze

  def self.call
    raise "Los datos de demostración solo se cargan en desarrollo" unless Rails.env.development?

    Company.transaction do
      company = User.find_by(email_address: ADMIN_EMAIL)&.company || Company.create!(name: "Distribuidora Demo Piloto", province: "Buenos Aires", routing_workday_minutes: 480,
        depot_latitude: -34.7970, depot_longitude: -58.3400, routing_return_to_depot: true)
      company.with_lock do
        unless company.delivery_runs.exists?(generation_key: "pilot:v1:published:1")
          raise "La empresa demo ya tiene datos; elegí otra base aislada" if company.users.exists? || company.customers.exists? || company.delivery_orders.exists?
          new(company).populate
        end
        new(company).ensure_previous
        new(company).ensure_recurring
        new(company).ensure_scale
        new(company).ensure_tomorrow
        new(company).ensure_fleet
      end
      company
    end
  end

  def initialize(company)
    @company = company
  end

  def populate
    admin = @company.users.create!(name: "Administración Demo", email_address: "admin@demo-piloto.test", password: PASSWORD,
      role: :administrator, status: :active)
    @company.update!(primary_administrator: admin)
    drivers = DRIVERS.map do |name, email|
      @company.users.create!(name: name, email_address: email, password: PASSWORD, role: :driver, status: :active)
    end
    vehicles = ensure_fleet(drivers: drivers)
    products = ensure_products
    customers = 36.times.map do |index|
      row, column = index.divmod(6)
      @company.customers.create!(external_code: "PILOTO-#{(index + 1).to_s.rjust(2, '0')}",
        name: "Comercio ficticio #{(index + 1).to_s.rjust(2, '0')}",
        address: "Punto ilustrativo #{index + 1}", city: "Adrogué", status: :active,
        latitude: -34.791 - row * 0.002, longitude: -58.336 - column * 0.002,
        location_verification: "manual", contact: "DEMO: coordenada sintética; no representa el domicilio")
    end
    today = @company.local_date
    orders = customers.each_with_index.map do |customer, index|
      start_hour = index.even? ? 8 : 13
      product = products[index % products.size]
      @company.delivery_orders.create!(customer: customer, scheduled_date: today,
        window_start: "#{start_hour}:00", window_end: "#{start_hour + 4}:00", service_minutes: 7,
        delivery_order_items_attributes: [ { product: product, description: product.name, unit: product.unit, quantity: 5 } ])
    end
    first = publish(admin, drivers.first, vehicles.first, today, orders.first(10), "Centro y sur", 1)
    second = publish(admin, drivers.second, vehicles.second, today, orders.slice(10, 10), "Centro y oeste", 2)
    draft = @company.delivery_runs.new(generation_key: "pilot:v1:draft", name: "Borrador · pendientes del día",
      scheduled_date: today, status: :draft, routing_origin: "company", vehicle: vehicles.third)
    DeliveryRunPlanner.call(company: @company, delivery_run: draft, order_ids: orders.slice(20, 8).map(&:id))
    # Eight orders remain unassigned. Twenty more are ready for a planning demo tomorrow.
    customers.first(20).each do |customer|
      product = products[1]
      @company.delivery_orders.create!(customer: customer, scheduled_date: today + 1,
        window_start: "09:00", window_end: "17:00", service_minutes: 7,
        delivery_order_items_attributes: [ { product: product, description: product.name, unit: product.unit, quantity: 4 } ])
    end
    first.visits.first(4).each { |visit| record_visit(visit, drivers.first, :completed, delivered: 5) }
    record_visit(first.visits[4], drivers.first, :completed, delivered: 2)
    record_visit(first.visits[5], drivers.first, :not_attended, delivered: 0)
    record_visit(second.visits.first, drivers.second, :completed, delivered: 5)
    first.update!(status: :in_progress, declared_started_at: Time.current - 2.hours, start_received_at: Time.current - 2.hours)
    second.update!(status: :in_progress, declared_started_at: Time.current - 90.minutes, start_received_at: Time.current - 90.minutes,
      declared_finished_at: Time.current, finish_received_at: Time.current)
    OperationsDriverAssignment.call(user: admin, run_id: first.id, driver_id: drivers.third.id,
      assignment_version: first.assignment_version, reason: "Demo: ausencia del chofer, se transfieren las paradas pendientes")
  end

  def ensure_previous
    return if @company.delivery_orders.exists?(import_key: "pilot:v1:previous:1")
    customer = @company.customers.find_by!(external_code: "PILOTO-36")
    @company.delivery_orders.create!(customer: customer, scheduled_date: @company.local_date - 1,
      import_key: "pilot:v1:previous:1", notes: "DEMO: pendiente de fecha anterior, sin resultado confirmado",
      delivery_order_items_attributes: [ { description: "Caja pendiente de demostración", unit: "box", quantity: 3 } ])
  end

  def ensure_recurring
    customer = @company.customers.find_by!(external_code: "PILOTO-01")
    group_key = @company.delivery_schedules.find_by(import_key: "pilot:v1:weekly:tu")&.group_key || SecureRandom.uuid
    { 2 => "tu", 4 => "th" }.each do |weekday, suffix|
      @company.delivery_schedules.find_or_create_by!(import_key: "pilot:v1:weekly:#{suffix}") do |schedule|
        schedule.assign_attributes(customer: customer, group_key: group_key, weekday: weekday,
          starts_on: @company.local_date, operation_kind: "pedido_semanal",
          notes: "DEMO: regla sintética de martes y jueves")
        schedule.delivery_schedule_items.build(description: "Caja habitual ficticia", unit: "box", quantity: 2)
      end
    end
    @company.delivery_schedules.find_or_create_by!(import_key: "pilot:v1:visit:we") do |schedule|
      schedule.assign_attributes(customer: @company.customers.find_by!(external_code: "PILOTO-02"), weekday: 3,
        starts_on: @company.local_date, operation_kind: "visita_semanal",
        notes: "DEMO: visita semanal sin mercadería")
    end
  end

  def ensure_fleet(drivers: @company.users.driver.order(:id).to_a)
    drivers.each_with_index.map do |driver, index|
      vehicle = @company.vehicles.find_or_create_by!(license_plate: "DEMO#{index + 1}AA") do |record|
        record.assign_attributes(name: "Unidad #{index + 1}", kind: index == 2 ? "car" : "van")
      end
      driver.update!(usual_vehicle: vehicle) unless driver.usual_vehicle_id == vehicle.id
      vehicle
    end
  end

  def ensure_products
    [ [ "Gaseosa 2 L", "unit" ], [ "Agua 500 ml", "pack" ], [ "Harina 1 kg", "bag" ],
      [ "Aceite 900 ml", "unit" ], [ "Arroz 1 kg", "bag" ], [ "Yerba 1 kg", "bag" ],
      [ "Leche 1 L", "box" ], [ "Azúcar 1 kg", "bag" ], [ "Fideos 500 g", "pack" ],
      [ "Galletitas 250 g", "pack" ], [ "Detergente 500 ml", "unit" ], [ "Papel 4 rollos", "pack" ] ].each_with_index.map do |(name, unit), index|
      @company.products.find_or_create_by!(sku: "DEMO-#{index + 1}") do |product|
        product.assign_attributes(name: name, unit: unit)
      end
    end
  end

  def ensure_scale
    drivers = DRIVERS.map do |name, email|
      @company.users.find_or_create_by!(email_address: email) do |user|
        user.assign_attributes(name: name, password: PASSWORD, role: :driver, status: :active)
      end
    end
    vehicles = ensure_fleet(drivers: drivers)
    extra_customers = (37..48).map do |number|
      index = number - 1
      @company.customers.find_or_create_by!(external_code: "PILOTO-#{number}") do |customer|
        row, column = (index - 36).divmod(6)
        city, base_latitude, base_longitude = number <= 42 ? [ "Burzaco", -34.825, -58.372 ] : [ "Claypole", -34.803, -58.335 ]
        customer.assign_attributes(name: "Comercio ficticio #{number}", address: "Punto ilustrativo #{number}", city: city,
          status: :active, latitude: number > 46 ? nil : base_latitude - row * 0.001,
          longitude: number > 46 ? nil : base_longitude - column * 0.001,
          location_verification: number > 46 ? "pending" : "manual",
          contact: "DEMO: coordenada sintética o pendiente; no representa el domicilio")
      end
    end
    original_customers = (1..12).map { |number| @company.customers.find_by!(external_code: "PILOTO-#{number.to_s.rjust(2, '0')}") }
    products = ensure_products
    orders = (original_customers + extra_customers).each_with_index.map do |customer, index|
      @company.delivery_orders.find_or_create_by!(import_key: "pilot:v2:extra:#{index + 1}") do |order|
        product = products[index % products.size]
        order.assign_attributes(customer: customer, scheduled_date: @company.local_date,
          window_start: "10:00", window_end: "18:00", service_minutes: 7,
          notes: "DEMO: pedido adicional de la jornada sintética")
        order.delivery_order_items.build(product: product, description: product.name, unit: product.unit, quantity: 3)
      end
    end
    [ [ 4, drivers[3], vehicles[3], orders.first(10) ], [ 5, drivers[4], vehicles[4], orders.slice(10, 10) ] ].each do |number, driver, vehicle, selected|
      next if @company.delivery_runs.exists?(generation_key: "pilot:v2:draft:#{number}")
      run = @company.delivery_runs.new(generation_key: "pilot:v2:draft:#{number}", name: "Borrador · unidad #{number}",
        scheduled_date: @company.local_date, status: :draft, driver: driver, vehicle: vehicle, routing_origin: "company")
      DeliveryRunPlanner.call(company: @company, delivery_run: run, order_ids: selected.map(&:id))
    end
  end

  def ensure_tomorrow
    tomorrow = @company.local_date + 1
    products = ensure_products
    customer_numbers = (1..38).to_a + [ 47, 48 ]
    customers = customer_numbers.map { |number| @company.customers.find_by!(external_code: "PILOTO-#{number.to_s.rjust(2, '0')}") }
    remaining = [ 60 - @company.delivery_orders.where(scheduled_date: tomorrow, operation_kind: "delivery").count, 0 ].max
    remaining.times do |index|
      customer = customers[index % customers.size]
      @company.delivery_orders.find_or_create_by!(import_key: "pilot:v3:tomorrow:#{tomorrow}:#{index + 1}") do |order|
        product = products[index % products.size]
        order.assign_attributes(customer: customer, scheduled_date: tomorrow, service_minutes: 7,
          window_start: index.even? ? "08:00" : "13:00", window_end: index.even? ? "12:00" : "18:00",
          notes: "DEMO: entrega de la próxima jornada")
        order.delivery_order_items.build(product: product, description: product.name, unit: product.unit, quantity: (index % 5) + 2)
      end
    end
    unless @company.delivery_orders.exists?(scheduled_date: tomorrow, operation_kind: "visit", notes: "DEMO: visita comercial sin mercadería")
      @company.delivery_orders.create!(import_key: "pilot:v3:tomorrow:#{tomorrow}:visit", customer: customers.last,
        scheduled_date: tomorrow, operation_kind: "visit", load_units: 0, service_minutes: 8,
        notes: "DEMO: visita comercial sin mercadería")
    end
    @company.incidents.find_or_create_by!(source_key: "pilot:v3:manual:1") do |incident|
      incident.assign_attributes(reporter: @company.primary_administrator, delivery_run: @company.delivery_runs.find_by!(generation_key: "pilot:v1:published:1"),
        kind: "vehicle", description: "DEMO: demora operativa informada por administración", occurred_at: Time.current)
    end
  end

  private

  def publish(admin, driver, vehicle, date, orders, name, number)
    run = @company.delivery_runs.new(generation_key: "pilot:v1:published:#{number}", name: name, scheduled_date: date,
      driver: driver, vehicle: vehicle, status: :draft, routing_origin: "company")
    DeliveryRunPlanner.call(company: @company, delivery_run: run, order_ids: orders.map(&:id))
    RoutePublication.use_manual!(user: admin, run: run)
    run
  end

  def record_visit(visit, driver, status, delivered:)
    visit.delivery_items.each { |item| item.update!(delivered_quantity: delivered) }
    visit.update!(status: status, confirmed_by: driver, confirmed_at: Time.current,
      failure_reason: delivered == 5 ? nil : delivered.zero? ? "closed" : "shortage")
  end
end
