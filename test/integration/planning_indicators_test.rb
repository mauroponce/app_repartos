require "test_helper"

class PlanningIndicatorsTest < ActionDispatch::IntegrationTest
  setup do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Indicadores")
    @company = Company.create!(name: "Indicadores", province_name: "Buenos Aires", business_type: "water_delivery",
      water_price_20l: 1000, water_price_12l: 700)
    @admin = @company.users.create!(name: "Admin", email_address: "indicators-admin@test.com", password: "Password123!", role: "admin")
    @driver = @company.users.create!(name: "Repartidor", email_address: "indicators-driver@test.com", password: "Password123!", role: "driver")
    @customer = @company.customers.create!(name: "Cliente", street: "Mitre", locality: locality)
    post session_path, params: { email_address: @admin.email_address, password: "Password123!" }
  end

  test "la jornada futura muestra planificación sin resultados comerciales ni avance" do
    date = Date.current + 1.day
    route = create_route(date)
    create_stop(route, date)

    get admin_planning_path(date: date)

    assert_select "#repartos-indicators", text: /Visitas previstas.*1.*Repartidores con visitas.*1/m
    assert_select "#repartos-indicators", text: /Ventas registradas|Cobros confirmados|Visitas resueltas/, count: 0
    assert_select "#repartos-indicators .rh-control-progress", count: 0
  end

  test "una jornada vacía muestra cero real y estado sin alertas" do
    get admin_planning_path(date: Date.current)

    assert_select "#repartos-indicators", text: /Visitas resueltas.*0 de 0/m
    assert_select "#repartos-indicators", text: /Sin visitas programadas/
    assert_select "#repartos-indicators", text: /Ventas registradas.*\$0/m
  end

  test "una visita sin compra cuenta como resuelta y una pendiente histórica no" do
    date = Date.current - 1.day
    route = create_route(date, status: "completed")
    closed = create_stop(route, date, status: "no_purchase")
    closed.update!(completed_at: Time.find_zone!(@company.time_zone).local(date.year, date.month, date.day, 12))
    create_stop(route, date)

    get admin_planning_path(date: date)

    assert_select "#repartos-indicators", text: /Visitas planificadas.*2.*Completadas en la jornada.*1.*50%.*No realizadas.*1/m
    assert_select "#repartos-indicators", text: /Ventas registradas.*\$0/m
    assert_select "#repartos-indicators a[href*='/admin/repartos/reportes']", count: 1
  end

  test "la selección de un repartidor acota visitas y cobros pero conserva excepciones globales" do
    date = Date.current
    route = create_route(date)
    create_stop(route, date)
    other_driver = @company.users.create!(name: "Otra repartidora", email_address: "indicators-other@test.com", password: "Password123!", role: "driver")
    other_route = @company.delivery_routes.create!(scheduled_date: date, driver: other_driver, status: "published")
    create_stop(other_route, date)
    @company.stops.create!(scheduled_date: date, customer: @customer)
    payment(route, "cash", "confirmed", 1200)
    payment(other_route, "cash", "confirmed", 800)

    get admin_planning_path(date: date, selection: "route:#{route.id}")

    assert_select "#repartos-indicators", text: /Visitas resueltas.*0 de 1/m
    assert_select "#repartos-indicators", text: /Cobros confirmados.*1\.200/m
    assert_select ".rh-control-attention", text: /1 visita sin asignar/
    assert_select ".rh-control-attention a[href*='unassigned']", count: 1

    get admin_planning_path(date: date, visit_status: "unassigned")
    assert_select "#repartos-indicators", text: /Visitas resueltas.*0 de 1/m
    assert_select "#repartos-indicators", text: /Ventas registradas|Cobros confirmados/, count: 0
  end

  test "el modo solo recorridos oculta comercio actual y conserva cobros históricos registrados" do
    @company.update!(driver_visit_only: true)
    date = Date.current
    route = create_route(date)
    create_stop(route, date, status: "visited")

    get admin_planning_path(date: date)
    assert_select "#repartos-indicators", text: /Recorridos finalizados/
    assert_select "#repartos-indicators", text: /Ventas registradas|Cobros confirmados/, count: 0

    past = date - 1.day
    historical_route = create_route(past, status: "completed")
    payment(historical_route, "cash", "confirmed", 500)
    get admin_planning_path(date: past)
    assert_select "#repartos-indicators", text: /Cobros confirmados.*500/m
  end

  test "el total confirmado excluye transferencias pendientes e incluye cobranzas independientes una sola vez" do
    route = create_route(Date.current)
    payment(route, "cash", "confirmed", 1000)
    payment(route, "transfer", "confirmed", 500)
    payment(route, "transfer", "pending", 700)

    get admin_planning_path(date: Date.current)

    assert_select "#repartos-indicators", text: /Cobros confirmados.*1\.500/m
    assert_select ".rh-indicator-breakdown", text: /Cobranzas independientes incluidas.*1\.500/m
    assert_select ".rh-indicator-breakdown", text: /Transferencias a revisar, excluidas.*700/m
    assert_select ".rh-control-attention", text: /1 transferencia a revisar/
  end

  test "las ventas cuentan entregas confirmadas y excluyen visitas sin compra" do
    route = create_route(Date.current)
    sold = @company.stops.create!(scheduled_date: Date.current, customer: @customer, delivery_route: route,
      water_planned_20l: 2, water_unit_price_20l: 1000)
    create_stop(route, Date.current, status: "no_purchase")
    result = DriverSync::ProcessOperation.new(user: @driver, params: { operation_id: SecureRandom.uuid,
      action: "close_stop", payload: { stop_id: sold.id, payload_version: 2,
        water_visit_version: sold.water_visit_version, status: "delivered", water_delivered_20l: 2,
        payments: { cash: "0", transfer: "0" } } }).call
    assert_equal "applied", result.operation.status

    get admin_planning_path(date: Date.current)

    assert_select "#repartos-indicators", text: /Visitas resueltas.*2 de 2/m
    assert_select "#repartos-indicators", text: /Ventas registradas.*2\.000.*1 venta registrada/m
    assert_select "#repartos-indicators a[href*='visit_status=sale']", count: 1
    assert_select "select[name='visit_status'] option[value='sale']", text: "Con venta"
    assert_select "#tracking-stop-#{sold.id}[data-sale='true']", count: 1
    assert_select "[data-sale='false']", count: 1
  end

  private

  def create_route(date, status: "published")
    @company.delivery_routes.create!(scheduled_date: date, driver: @driver, status: status)
  end

  def create_stop(route, date, status: "pending")
    @company.stops.create!(scheduled_date: date, customer: @customer, delivery_route: route, status: status)
  end

  def payment(route, method, status, amount)
    @company.water_payments.create!(customer: @customer, actor: route.driver, delivery_route: route,
      method: method, status: status, source: "driver", amount: amount, received_at: route.scheduled_date.noon)
  end
end
