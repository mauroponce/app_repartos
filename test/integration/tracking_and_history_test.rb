require "test_helper"

class TrackingAndHistoryTest < ActionDispatch::IntegrationTest
  setup do
    @locality = Locality.create!(
      province_code: "AR-B",
      province_name: "Buenos Aires",
      name: "Lanús",
      latitude: -34.7067,
      longitude: -58.3964
    )

    @company_a = Company.create!(
      name: "Distribuidora Austral",
      province_name: "Buenos Aires",
      time_zone: "America/Argentina/Buenos_Aires",
      depot_latitude: -34.7067,
      depot_longitude: -58.3964
    )
    @admin_a = @company_a.users.create!(
      name: "Encargado Austral",
      email_address: "admin_austral@rutahoy.test",
      password: "password123",
      role: "admin"
    )
    @driver_a1 = @company_a.users.create!(
      name: "Martín Gómez",
      email_address: "martin@rutahoy.test",
      password: "password123",
      role: "driver",
      color: "#2362d4"
    )
    @driver_a2 = @company_a.users.create!(
      name: "Lucía Sosa",
      email_address: "lucia@rutahoy.test",
      password: "password123",
      role: "driver",
      color: "#04806e"
    )
    @vehicle_a = @company_a.vehicles.create!(
      name: "Partner",
      license_plate: "AF456GH",
      vehicle_type: "van"
    )
    @customer_a1 = @company_a.customers.create!(
      name: "Panadería El Sol",
      street: "Hipólito Yrigoyen",
      street_number: "4500",
      locality: @locality
    )
    @customer_a2 = @company_a.customers.create!(
      name: "Autoservicio Norte",
      street: "25 de Mayo",
      street_number: "320",
      locality: @locality
    )

    @company_b = Company.create!(
      name: "Bebidas Otra Empresa",
      province_name: "Buenos Aires"
    )
    @driver_b = @company_b.users.create!(
      name: "Repartidor Intruso B",
      email_address: "Repartidor_b@rutahoy.test",
      password: "password123",
      role: "driver"
    )
    @customer_b = @company_b.customers.create!(
      name: "Cliente Confidencial B",
      street: "Belgrano",
      street_number: "999",
      locality: @locality
    )
  end

  test "live tracking shows clean empty state when no routes exist for today" do
    sign_in_as(@admin_a)

    get admin_planning_path
    assert_response :success
    assert_includes response.body, "No hay visitas programadas para esta jornada"
    assert_select "#repartos-indicators", text: /0 de 0/
  end

  test "la tabla muestra números consecutivos aunque el repaso haya dejado un salto interno" do
    route = @company_a.delivery_routes.create!(scheduled_date: Date.current, driver: @driver_a1, status: "in_progress")
    first = @company_a.stops.create!(customer: @customer_a1, delivery_route: route, scheduled_date: Date.current, position: 1)
    second = @company_a.stops.create!(customer: @customer_a2, delivery_route: route, scheduled_date: Date.current,
      position: 3, status: "not_delivered", completed_at: Time.current, closed_by: @driver_a1)
    sign_in_as(@admin_a)

    get admin_planning_path(date: Date.current)

    assert_response :success
    assert_select "#tracking-stop-#{first.id} .rh-index-badge", text: "1"
    assert_select "#tracking-stop-#{second.id} .rh-index-badge", text: "2"
    assert_equal 3, second.reload.position
  end

  test "live tracking renders all route statuses, driver progress bar, stop summaries, collections and evidences" do
    today = Date.current
    tz = ActiveSupport::TimeZone[@company_a.time_zone]

    in_progress_route = @company_a.delivery_routes.create!(
      scheduled_date: today,
      driver: @driver_a1,
      vehicle: @vehicle_a,
      name: "Zona Centro",
      status: "in_progress",
      departure_time: "08:00"
    )

    delivered_stop = @company_a.stops.create!(
      scheduled_date: today,
      delivery_route: in_progress_route,
      customer: @customer_a1,
      position: 1,
      status: "delivered",
      remito_number: "R-0001-4821",
      amount_to_collect: 25000,
      collected_amount: 25000,
      payment_method: "cash",
      receiver_name: "Carlos Pérez",
      driver_notes: "Entregado en depósito lateral",
      notes: "Tocar timbre azul",
      completed_at: tz.local(today.year, today.month, today.day, 10, 35)
    )
    attach_evidence(delivered_stop, kind: "photo", uploaded_by: @driver_a1)
    attach_evidence(delivered_stop, kind: "signature", uploaded_by: @driver_a1)

    failed_stop = @company_a.stops.create!(
      scheduled_date: today,
      delivery_route: in_progress_route,
      customer: @customer_a2,
      position: 2,
      status: "not_delivered",
      amount_to_collect: 18000,
      collected_amount: 0,
      failure_reason: "closed",
      driver_notes: "Persiana baja sin atención",
      completed_at: tz.local(today.year, today.month, today.day, 11, 10)
    )

    @company_a.stops.create!(
      scheduled_date: today,
      delivery_route: in_progress_route,
      customer: @customer_a1,
      position: 3,
      status: "rescheduled",
      rescheduled_to_date: today + 1.day,
      completed_at: tz.local(today.year, today.month, today.day, 11, 45)
    )

    @company_a.stops.create!(
      scheduled_date: today,
      delivery_route: in_progress_route,
      customer: @customer_a2,
      position: 4,
      status: "pending",
      amount_to_collect: 12000,
      estimated_arrival_time: "12:30"
    )

    @company_a.delivery_routes.create!(
      scheduled_date: today,
      driver: @driver_a2,
      status: "draft",
      name: "Borrador Tarde"
    )
    @company_a.delivery_routes.create!(
      scheduled_date: today,
      driver: @driver_a2,
      status: "published",
      name: "Publicada Mediodía"
    )
    @company_a.delivery_routes.create!(
      scheduled_date: today,
      driver: @driver_a2,
      status: "completed",
      name: "Finalizada Temprano"
    )

    sign_in_as(@admin_a)
    get admin_planning_path
    assert_response :success

    # Resumen diario (3 cerradas de 4 totales = 75%).
    assert_select "#repartos-indicators", text: /3 de 4/

    # Resumen por parada: estados, hora de cierre, monto cobrado vs a cobrar, medio de pago, notas y evidencias
    assert_includes response.body, "Entregado"
    assert_includes response.body, "No entregado"
    assert_includes response.body, "Reprogramado"
    assert_includes response.body, "Pendiente"
    assert_includes response.body, "10:35"
    assert_includes response.body, "$25.000"
    get admin_stop_path(delivered_stop)
    assert_response :success
    assert_includes response.body, "Entregado en depósito lateral"
    assert_includes response.body, "Tocar timbre azul"
    assert_includes response.body, "Efectivo"
    assert_includes response.body, "Foto"
    assert_includes response.body, "Firma"
    get admin_stop_path(failed_stop)
    assert_response :success
    assert_includes response.body, "11:10"
    assert_includes response.body, "$18.000"
    assert_includes response.body, "Comercio cerrado"
  end

  test "history filters by date range and driver, aggregates collections by payment method, and renders read-only detail" do
    route_old = @company_a.delivery_routes.create!(
      scheduled_date: Date.current - 10.days,
      driver: @driver_a1,
      vehicle: @vehicle_a,
      name: "Jornada Vieja",
      status: "completed"
    )
    @company_a.stops.create!(
      scheduled_date: Date.current - 10.days,
      delivery_route: route_old,
      customer: @customer_a1,
      status: "delivered",
      remito_number: "REM-OLD-01",
      amount_to_collect: 10000,
      collected_amount: 10000,
      payment_method: "cash"
    )

    route_recent_d1 = @company_a.delivery_routes.create!(
      scheduled_date: Date.current - 2.days,
      driver: @driver_a1,
      vehicle: @vehicle_a,
      name: "Reparto Martes Martín",
      status: "completed"
    )
    @company_a.stops.create!(
      scheduled_date: Date.current - 2.days,
      delivery_route: route_recent_d1,
      customer: @customer_a1,
      position: 1,
      status: "delivered",
      remito_number: "REM-201",
      merchandise_summary: "12 cajones gaseosa",
      amount_to_collect: 30000,
      collected_amount: 30000,
      payment_method: "cash"
    )
    @company_a.stops.create!(
      scheduled_date: Date.current - 2.days,
      delivery_route: route_recent_d1,
      customer: @customer_a2,
      position: 2,
      status: "delivered",
      remito_number: "REM-202",
      amount_to_collect: 45000,
      collected_amount: 45000,
      payment_method: "transfer"
    )
    @company_a.stops.create!(
      scheduled_date: Date.current - 2.days,
      delivery_route: route_recent_d1,
      customer: @customer_a2,
      position: 3,
      status: "not_delivered",
      remito_number: "REM-203",
      failure_reason: "rejected",
      driver_notes: "Pedido duplicado según encargado"
    )
    @company_a.stops.create!(
      scheduled_date: Date.current - 2.days,
      delivery_route: route_recent_d1,
      customer: @customer_a1,
      position: 4,
      status: "rescheduled",
      remito_number: "REM-204",
      rescheduled_to_date: Date.current + 1.day
    )

    route_recent_d2 = @company_a.delivery_routes.create!(
      scheduled_date: Date.current - 1.day,
      driver: @driver_a2,
      name: "Reparto Miércoles Lucía",
      status: "completed"
    )
    @company_a.stops.create!(
      scheduled_date: Date.current - 1.day,
      delivery_route: route_recent_d2,
      customer: @customer_a2,
      status: "delivered",
      remito_number: "REM-301",
      collected_amount: 20000,
      payment_method: "check"
    )

    # Ruta en curso hoy NO debe aparecer en historial
    today_open_route = @company_a.delivery_routes.create!(
      scheduled_date: Date.current,
      driver: @driver_a1,
      name: "Ruta Abierta Hoy",
      status: "in_progress"
    )

    sign_in_as(@admin_a)

    # Listado general de historial
    get admin_reports_path
    assert_response :success
    assert_includes response.body, "Jornada Vieja"
    assert_includes response.body, "Reparto Martes Martín"
    assert_includes response.body, "Reparto Miércoles Lucía"
    assert_not_includes response.body, "Ruta Abierta Hoy"
    assert_not_includes response.body, "history-route-#{today_open_route.id}"

    # Totales de cobranza rendida y desglose por método de pago
    assert_includes response.body, "$75.000" # Ruta reciente Martín (30k efectivo + 45k transferencia)
    assert_includes response.body, "Efectivo: $30.000"
    assert_includes response.body, "Transferencia: $45.000"
    assert_includes response.body, "Cheque: $20.000"

    # Filtro por rango de fechas (excluye Jornada Vieja de hace 10 días)
    get admin_reports_path, params: {
      from: (Date.current - 3.days).iso8601,
      to: Date.current.iso8601
    }
    assert_response :success
    assert_not_includes response.body, "Jornada Vieja"
    assert_includes response.body, "Reparto Martes Martín"
    assert_includes response.body, "Reparto Miércoles Lucía"

    # Filtro combinado por fecha + Repartidor
    get admin_reports_path, params: {
      from: (Date.current - 3.days).iso8601,
      to: Date.current.iso8601,
      driver_id: @driver_a2.id
    }
    assert_response :success
    assert_not_includes response.body, "Reparto Martes Martín"
    assert_includes response.body, "Reparto Miércoles Lucía"

    # Detalle de solo lectura (carga completa y por Turbo Frame drawer)
    get admin_reports_path, params: { route_id: route_recent_d1.id }
    assert_response :success
    assert_includes response.body, "Solo lectura"
    assert_includes response.body, "REM-201"
    assert_includes response.body, "12 cajones gaseosa"
    assert_includes response.body, "REM-203"
    assert_includes response.body, "Rechazó el pedido"
    assert_includes response.body, "Pedido duplicado según encargado"
    assert_select "#history-selected-route form", count: 0

    get admin_reports_path(route_id: route_recent_d1.id), headers: { "Turbo-Frame" => "drawer" }
    assert_response :success
    assert_select "turbo-frame#drawer"
    assert_includes response.body, "REM-203"
    assert_includes response.body, "Rechazó el pedido"
  end

  test "historial de recorridos muestra visita realizada sin cobro ficticio" do
    @company_a.update!(driver_visit_only: true)
    route = @company_a.delivery_routes.create!(scheduled_date: Date.yesterday, driver: @driver_a1, status: "completed")
    @company_a.stops.create!(scheduled_date: Date.yesterday, delivery_route: route,
      customer: @customer_a1, status: "visited")
    sign_in_as(@admin_a)
    get admin_reports_path(route_id: route.id)
    assert_response :success
    assert_select "#history-selected-route", text: /Visitas realizadas: 1/
    assert_select "#history-selected-route", text: /Visita realizada/
    assert_select "#history-selected-route", text: /Cobros registrados:/, count: 0
    assert_select "th", text: "Cobranza rendida", count: 0
  end

  test "strict multi-tenant isolation prevents seeing or querying another company routes in tracking and history" do
    foreign_today_route = @company_b.delivery_routes.create!(
      scheduled_date: Date.current,
      driver: @driver_b,
      name: "Ruta Secreta Hoy B",
      status: "in_progress"
    )
    @company_b.stops.create!(
      scheduled_date: Date.current,
      delivery_route: foreign_today_route,
      customer: @customer_b,
      status: "delivered",
      collected_amount: 99000,
      payment_method: "cash"
    )

    foreign_past_route = @company_b.delivery_routes.create!(
      scheduled_date: Date.current - 1.day,
      driver: @driver_b,
      name: "Ruta Histórica Secreta B",
      status: "completed"
    )
    @company_b.stops.create!(
      scheduled_date: Date.current - 1.day,
      delivery_route: foreign_past_route,
      customer: @customer_b,
      status: "delivered",
      remito_number: "REM-SECRETO-B",
      collected_amount: 88000,
      payment_method: "transfer"
    )

    sign_in_as(@admin_a)

    get admin_planning_path
    assert_response :success
    assert_not_includes response.body, "Repartidor Intruso B"
    assert_not_includes response.body, "Cliente Confidencial B"
    assert_not_includes response.body, "Ruta Secreta Hoy B"
    assert_not_includes response.body, "$99.000"

    get admin_reports_path
    assert_response :success
    assert_not_includes response.body, "Repartidor Intruso B"
    assert_not_includes response.body, "Ruta Histórica Secreta B"
    assert_not_includes response.body, "REM-SECRETO-B"
    assert_not_includes response.body, "$88.000"

    # Pasar driver_id de otra empresa no filtra ni expone datos ajenos
    get admin_reports_path, params: { driver_id: @driver_b.id }
    assert_response :success
    assert_not_includes response.body, "Ruta Histórica Secreta B"

    # Pedir detalle de route_id de otra empresa responde 404 Not Found
    get admin_reports_path, params: { route_id: foreign_past_route.id }
    assert_response :not_found

    # Un usuario con rol driver no puede ingresar a vistas de administración
    delete session_path
    sign_in_as(@driver_a1)
    get admin_planning_path
    assert_redirected_to driver_today_path
    get admin_reports_path
    assert_redirected_to driver_today_path
  end

  test "invalid driver filters are ignored and legacy urls redirect with context" do
    route = @company_a.delivery_routes.create!(scheduled_date: Date.yesterday, driver: @driver_a1, status: "completed", name: "Ruta histórica")
    sign_in_as(@admin_a)
    get admin_planning_path(date: Date.yesterday, driver_id: @driver_b.id)
    assert_response :success
    assert_includes response.body, "Ruta histórica"
    get admin_history_path(from: Date.yesterday, driver_id: @driver_a1.id, route_id: route.id)
    assert_redirected_to admin_reports_path(from: Date.yesterday, driver_id: @driver_a1.id, route_id: route.id)
    get admin_route_reconciliations_path(date: Date.yesterday, driver_id: @driver_a1.id)
    assert_redirected_to admin_planning_path(date: Date.yesterday, driver_id: @driver_a1.id)
  end

  test "historical table keeps inactive drivers and lists each route for reconciliation" do
    @driver_a1.update!(active: false)
    routes = 2.times.map do |i|
      @company_a.delivery_routes.create!(scheduled_date: Date.yesterday, driver: @driver_a1, status: "completed", name: "Ruta #{i}")
    end
    sign_in_as(@admin_a)
    get admin_planning_path(date: Date.yesterday, selection: "route:#{routes.first.id}")
    assert_response :success
    assert_includes response.body, @driver_a1.name
    assert_includes response.body, "No tiene visitas asignadas"
    assert_select "a[href=?]", admin_planning_path(date: Date.yesterday, selection: "route:#{routes.last.id}")
    get admin_planning_path(date: Date.yesterday, selection: "route:#{routes.last.id}")
    assert_response :success
    assert_includes response.body, @driver_a1.name
  end

  test "route drawer includes skipped stops" do
    route = @company_a.delivery_routes.create!(scheduled_date: Date.yesterday, status: "completed")
    @company_a.stops.create!(scheduled_date: Date.yesterday, delivery_route: route, customer: @customer_a1, status: "skipped")
    sign_in_as(@admin_a)
    get admin_reports_path(route_id: route.id), headers: { "Turbo-Frame" => "drawer" }
    assert_response :success
    assert_includes response.body, "Paradas omitidas"
    assert_includes response.body, @customer_a1.display_name
  end

  test "tracking distinguishes route states and filters visits" do
    draft = @company_a.delivery_routes.create!(scheduled_date: Date.yesterday, status: "draft", name: "Borrador")
    published = @company_a.delivery_routes.create!(scheduled_date: Date.yesterday, status: "published", name: "Publicada")
    @company_a.stops.create!(scheduled_date: Date.yesterday, delivery_route: draft, customer: @customer_a1, status: "pending")
    @company_a.stops.create!(scheduled_date: Date.yesterday, delivery_route: published, customer: @customer_a2, status: "pending")
    sign_in_as(@admin_a)
    get admin_planning_path(date: Date.yesterday, search: "Norte", visit_status: "pending")
    assert_response :success
    assert_includes response.body, "Borrador"
    assert_includes response.body, "Publicada"
    assert_select "#tracking-stops tr", count: 2
    assert_select "#tracking-stop-#{published.stops.first.id}[data-search*='norte']"
    assert_select "select[name=visit_status] option[selected][value=pending]"
  end

  test "report totals include routes beyond the first page" do
    101.times do |i|
      route = @company_a.delivery_routes.create!(scheduled_date: Date.yesterday, status: "completed", name: "Ruta #{i}")
      @company_a.stops.create!(scheduled_date: Date.yesterday, delivery_route: route, customer: @customer_a1, status: "delivered", collected_amount: 100, payment_method: "cash")
    end
    sign_in_as(@admin_a)
    get admin_reports_path(from: Date.yesterday, to: Date.yesterday)
    assert_response :success
    assert_includes response.body, "101"
    assert_includes response.body, "Página 1 de 2"
    assert_includes response.body, "10.100"
    assert_select "tr[id^=history-route-]", count: 100
  end

  private

  def sign_in_as(user)
    post session_path, params: { email_address: user.email_address, password: "password123" }
  end

  def attach_evidence(stop, kind:, uploaded_by:)
    evidence = StopEvidence.new(
      company: stop.company,
      stop: stop,
      uploaded_by: uploaded_by,
      operation_id: SecureRandom.uuid,
      evidence_uuid: SecureRandom.uuid,
      kind: kind
    )
    evidence.file.attach(
      io: StringIO.new("\x89PNG\r\n\x1a\nfake-png-content"),
      filename: "#{kind}.png",
      content_type: "image/png"
    )
    evidence.save!
    evidence
  end
end
