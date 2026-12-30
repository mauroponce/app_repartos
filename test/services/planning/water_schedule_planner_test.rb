require "test_helper"

class Planning::WaterSchedulePlannerTest < ActiveSupport::TestCase
  setup do
    @date = Date.current.next_occurring(:monday)
    @locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Banfield")
    @company = Company.create!(name: "Agua recorridos", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 2000, water_price_12l: 1500)
    @juan = @company.users.create!(name: "Juan", email_address: "juan-#{SecureRandom.hex(4)}@test.local", role: "driver", password: "password123")
    @pedro = @company.users.create!(name: "Pedro", email_address: "pedro-#{SecureRandom.hex(4)}@test.local", role: "driver", password: "password123")
  end

  test "aplica repartidor habitual de la recurrencia, orden habitual y conserva instantáneas" do
    a = customer("A", driver: @juan)
    b = customer("B", driver: @juan)
    c = customer("C", driver: @juan)
    first = schedule(a, driver: @pedro, order: 2)
    schedule(b, driver: @pedro, order: 1)
    schedule(c, driver: @pedro)
    thursday = a.customer_schedules.create!(company: @company, weekday: 4, starts_on: @date, interval_weeks: 1, usual_driver: @juan)
    materialize(@date)
    route = @company.delivery_routes.find_by!(scheduled_date: @date, driver: @pedro)
    assert_nil route.vehicle_id
    assert_equal %w[B A C], route.stops.ordered.map { |stop| stop.customer.name }
    stop = route.stops.find_by!(customer: a)
    assert_equal [ @pedro.id, 2 ], [ stop.water_usual_driver_id, stop.water_usual_order ]
    first.update!(usual_driver: @juan, usual_order: 7, time_window_mode: "afternoon")
    Planning::SyncCustomerFutureStops.new(customer: a, previous_usual_driver_id: @juan.id).call
    assert_equal [ @juan.id, 7, "afternoon" ], stop.reload.attributes.values_at("water_usual_driver_id", "water_usual_order", "time_window_mode")
    assert_equal @juan.id, stop.delivery_route.driver_id
    materialize(@date + 3)
    assert_equal @juan.id, @company.stops.find_by!(customer_schedule: thursday, scheduled_date: @date + 3).delivery_route.driver_id
    assert_equal 0, materialize(@date)
    assert_equal %w[B C], route.stops.reload.ordered.map { |entry| entry.customer.name }
  end

  test "respeta ausencias y deja pendientes si no hay cobertura" do
    a = customer("A", driver: @juan)
    schedule(a, driver: @juan)
    @company.driver_absences.create!(driver: @juan, starts_on: @date, ends_on: @date, reason: "sick")
    materialize(@date)
    stop = @company.stops.find_by!(customer: a)
    assert_nil stop.delivery_route_id
    assert_empty Routing::ClusterPlanner.new(company: @company, scheduled_date: @date).call
    @company.driver_absences.first.update!(replacement_driver: @pedro)
    Routing::ClusterPlanner.new(company: @company, scheduled_date: @date).call
    assert_equal @pedro.id, stop.reload.delivery_route.driver_id
    assert_equal @juan.id, stop.water_usual_driver_id
  end

  test "incorpora visitas a rutas disponibles sin crear otra para el mismo repartidor" do
    route = @company.delivery_routes.create!(scheduled_date: @date, driver: @juan, status: "published", departure_time: "08:00", origin_type: "first_stop")
    a = customer("A", driver: @juan)
    schedule(a, driver: @juan)
    materialize(@date)
    assert_equal route.id, @company.stops.find_by!(customer: a).delivery_route_id
    assert_equal "published", route.reload.status
    assert_equal 1, @company.delivery_routes.for_date(@date).where(driver: @juan).count
  end

  test "incorpora una visita nueva en ejecución sin mover la próxima pendiente" do
    route = @company.delivery_routes.create!(scheduled_date: @date, driver: @juan, status: "in_progress",
      departure_time: "08:00", origin_type: "first_stop")
    upcoming = @company.stops.create!(scheduled_date: @date, customer: customer("Próxima"),
      delivery_route: route, position: 1)
    client = customer("Adicional", driver: @juan)
    schedule(client, driver: @juan)

    materialize(@date)

    assert_equal route.id, @company.stops.find_by!(customer: client).delivery_route_id
    assert_equal upcoming.id, route.stops.reload.ordered.first.id
    assert_equal "in_progress", route.reload.status
  end

  test "anexa al borrador conservando la secuencia y actualiza estimaciones" do
    route = @company.delivery_routes.create!(scheduled_date: @date, driver: @juan, status: "draft", departure_time: "08:00", origin_type: "first_stop")
    existing = @company.stops.create!(scheduled_date: @date, customer: customer("Existente"), delivery_route: route, position: 3, estimated_arrival_time: "09:45")
    a = customer("A", driver: @juan)
    schedule(a, driver: @juan, order: 1)
    materialize(@date)
    assert_equal [ existing.id, @company.stops.find_by!(customer: a).id ], route.stops.reload.ordered.pluck(:id)
    assert_equal 1, existing.reload.position
    assert existing.estimated_arrival_time.present?
  end

  test "una reasignación puntual conserva visitas, orden, productos y repartidor habitual" do
    a = customer("A", driver: @juan)
    b = customer("B", driver: @juan)
    first = schedule(a, driver: @juan, order: 1)
    schedule(b, driver: @juan, order: 2)
    materialize(@date)
    route = @company.delivery_routes.find_by!(driver: @juan, scheduled_date: @date)
    before = route.stops.ordered.map { |stop| [ stop.id, stop.position, stop.amount_to_collect, stop.water_unit_price_20l, stop.notes ] }
    result = Planning::ReassignDriver.new(delivery_route: route, new_driver: @pedro).call
    assert_equal @pedro.id, result.driver_id
    assert_equal before, result.stops.reload.ordered.map { |stop| [ stop.id, stop.position, stop.amount_to_collect, stop.water_unit_price_20l, stop.notes ] }
    assert_equal @juan.id, a.reload.usual_driver_id
    assert_equal @juan.id, first.reload.usual_driver_id
  end

  test "no asigna ni reconstruye repartidores en visitas históricas o reintentos" do
    customer = customer("Histórico", driver: @juan)
    recurrence = schedule(customer, driver: @juan)
    stop = @company.stops.create!(scheduled_date: @date, customer: customer, customer_schedule: recurrence)
    Routing::ClusterPlanner.new(company: @company, scheduled_date: @date).call
    assert_nil stop.reload.delivery_route_id
  end

  test "optimizar una ruta es puntual y no cambia el orden de la recurrencia" do
    first = schedule(customer("Primero", driver: @juan), driver: @juan, order: 2)
    second = schedule(customer("Segundo", driver: @juan), driver: @juan, order: 1)
    materialize(@date)
    route = @company.delivery_routes.find_by!(driver: @juan, scheduled_date: @date)
    Routing::RouteEstimator.new(route).call(optimize: true)
    assert_equal [ 2, 1 ], [ first.reload.usual_order, second.reload.usual_order ]
  end

  test "optimización conserva posiciones sin coordenadas" do
    @company.update!(use_vehicles: false)
    first = customer("Sin ubicación A", driver: @juan)
    middle = customer("Ubicado", driver: @juan)
    middle.update!(latitude: -34.7, longitude: -58.4, location_status: "needs_review")
    last = customer("Sin ubicación B", driver: @juan)
    [ first, middle, last ].each_with_index { |client, index| schedule(client, driver: @juan, order: index + 1) }
    materialize(@date)
    route = @company.delivery_routes.find_by!(driver: @juan, scheduled_date: @date)
    assert_empty route.publication_errors
    Routing::RouteEstimator.new(route).call(optimize: true)
    assert_equal [ first.id, middle.id, last.id ], route.stops.reload.ordered.pluck(:customer_id)
  end

  test "conserva visitas omitidas y aísla las empresas" do
    own = customer("Omitido", driver: @juan)
    recurrence = schedule(own, driver: @juan)
    skipped = @company.stops.create!(scheduled_date: @date, customer: own, customer_schedule: recurrence, status: "skipped")
    other = Company.create!(name: "Otra agua", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 2000, water_price_12l: 1500)
    other_driver = other.users.create!(name: "Otro", email_address: "otro-#{SecureRandom.hex(4)}@test.local", role: "driver", password: "password123")
    other_customer = other.customers.create!(name: "Ajeno", street: "Otra", locality: @locality, usual_driver: other_driver)
    other_stop = other.stops.create!(scheduled_date: @date, customer: other_customer)
    assert_equal 0, materialize(@date)
    assert_equal "skipped", skipped.reload.status
    assert_nil other_stop.reload.delivery_route_id
    assert_equal 0, other.delivery_routes.count
  end

  test "los reintentos puntuales conservan sus productos al asignarse al repartidor general" do
    customer = customer("Reintento", driver: @juan)
    retry_stop = @company.stops.create!(scheduled_date: @date, customer: customer, notes: "Reintento de visita #1",
      water_planned_20l: 2, water_unit_price_20l: 1800, amount_to_collect: 3600)
    Routing::ClusterPlanner.new(company: @company, scheduled_date: @date).call
    assert_equal @juan.id, retry_stop.reload.delivery_route.driver_id
    assert_equal [ 2, 1800, 3600, "Reintento de visita #1" ], retry_stop.attributes.values_at("water_planned_20l", "water_unit_price_20l", "amount_to_collect", "notes")
  end

  test "congela precios de catálogo y configuración de productos retornables y descartables" do
    client = customer("Productos", driver: @juan)
    schedule(client, driver: @juan)
    type = @company.returnable_container_types.create!(name: "Sifón")
    soda = @company.products.create!(name: "Pack soda", sale_unit: "pack", price: 1500, returnable_container_type: type, containers_per_unit: 6)
    disposable = @company.products.create!(name: "Botella", sale_unit: "unit", price: 500)
    client.customer_products.create!(company: @company, product: soda, usual_quantity: 2, special_price: 1200)
    client.customer_products.create!(company: @company, product: disposable, usual_quantity: 1)
    materialize(@date)
    stop = @company.stops.find_by!(customer: client)
    line = stop.stop_product_lines.find_by!(product: soda)
    assert_equal [ 2, 1500, "pack", type.id, 6, false ],
      line.attributes.values_at("planned_quantity", "unit_price", "sale_unit", "returnable_container_type_id", "containers_per_unit", "operational")
    line = stop.stop_product_lines.find_by!(product: disposable)
    assert_equal [ 1, 500, "unit", nil ], line.attributes.values_at("planned_quantity", "unit_price", "sale_unit", "returnable_container_type_id")
    refute stop.dynamic_delivery_required?
  end

  test "las fases quincenales alternan durante cuatro semanas" do
    a = customer("Fase A", driver: @juan)
    b = customer("Fase B", driver: @juan)
    a.customer_schedules.create!(company: @company, weekday: 1, starts_on: @date, interval_weeks: 2, usual_driver: @juan)
    b.customer_schedules.create!(company: @company, weekday: 1, starts_on: @date + 7, interval_weeks: 2, usual_driver: @juan)
    4.times do |week|
      date = @date + 7 * week
      assert_equal 1, materialize(date)
      assert_equal(week.even? ? "Fase A" : "Fase B", @company.stops.find_by!(scheduled_date: date).customer.name)
    end
  end

  private

  def customer(name, driver: nil)
    @company.customers.create!(name: name, street: "Calle #{name}", locality: @locality, usual_driver: driver, water_usual_20l: 1)
  end

  def schedule(customer, driver: nil, order: nil)
    customer.customer_schedules.create!(company: @company, weekday: 1, starts_on: @date, interval_weeks: 1, usual_driver: driver, usual_order: order)
  end

  def materialize(date)
    Planning::MaterializeDayStops.new(company: @company, scheduled_date: date).call
  end
end
