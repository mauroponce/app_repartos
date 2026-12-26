require "test_helper"
require "stringio"

class DailyDeliveriesTest < ActionDispatch::IntegrationTest
  setup do
    @locality = Locality.create!(georef_id: "phase3-#{SecureRandom.hex(6)}", province_code: "AR-B",
      province_name: "Buenos Aires", department_name: "Zona Sur", name: "Banfield")
    @company = Company.create!(name: "Distribuidora prueba", province_name: "Buenos Aires")
    @other = Company.create!(name: "Otra distribuidora", province_name: "Buenos Aires")
    @admin = @company.users.create!(name: "Admin", email_address: "admin-#{SecureRandom.hex(5)}@example.test", password: "password123", role: "admin")
    @driver = @company.users.create!(name: "Chofer", email_address: "driver-#{SecureRandom.hex(5)}@example.test", password: "password123", role: "driver")
    @vehicle = @company.vehicles.create!(name: "Furgón", vehicle_type: "van", status: "active")
    @customers = 3.times.map do |i|
      @company.customers.create!(name: "Comercio #{i}", external_code: "C-#{format('%03d', i + 1)}",
        street: "Mitre", street_number: (100 + i).to_s, locality: @locality,
        latitude: -34.74 + i * 0.001, longitude: -58.4 + i * 0.001, location_status: "confirmed")
    end
    @other_customer = @other.customers.create!(name: "Secreto", external_code: "X-001", street: "Mitre", locality: @locality)
    post session_path, params: { email_address: @admin.email_address, password: "password123" }
  end

  def row(code:, customer: "C-001", remito: "R-1", date: Date.current, packages: "2", amount: "123,50")
    { "external_code" => code, "customer_code" => customer, "remito_number" => remito,
      "scheduled_date" => date.strftime("%d/%m/%Y"), "packages_count" => packages, "amount_to_collect" => amount }
  end

  def batch(*entries)
    item = @company.delivery_imports.create!(uploaded_by: @admin, filename: "prueba.csv", total_rows: entries.size)
    entries.each_with_index { |data, i| item.rows.create!(company: @company, row_number: i + 2, data: data) }
    Imports::ReviewDeliveries.new(batch: item).call
    item
  end

  def close_visit(stop, status:, date: nil, collected: nil, operation_id: SecureRandom.uuid)
    DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: operation_id, action: "close_stop",
      payload: { stop_id: stop.id, status: status,
        rescheduled_to_date: date&.iso8601, collected_amount: collected,
        payment_method: collected ? "cash" : nil, failure_reason: status == "delivered" ? nil : "closed" }
    }).call
  end

  def published_route_for(stop)
    route = @company.delivery_routes.create!(scheduled_date: stop.scheduled_date, driver: @driver,
      vehicle: @vehicle, status: "published", published_at: Time.current)
    stop.update!(delivery_route: route, position: 1)
    route
  end

  test "CSV y XLSX se importan sin perder ceros y no repiten entregas" do
    csv = "Código entrega;Código cliente;Número remito;Fecha entrega;Bultos;Importe a cobrar\n00001;C-001;000099;#{Date.current.strftime('%d/%m/%Y')};2;1234,50\n"
    upload = Rack::Test::UploadedFile.new(StringIO.new(csv), "text/csv", original_filename: "entregas.csv")
    post admin_delivery_imports_path, params: { file: upload }
    assert_response :redirect
    first = @company.delivery_imports.last
    assert_equal "ready", first.rows.first.status
    get admin_delivery_import_path(first)
    assert_response :success
    assert_select "summary", text: /000099/
    get template_admin_delivery_imports_path
    assert_response :success
    assert_includes response.body, "Código entrega"
    post commit_admin_delivery_import_path(first)
    assert_equal 1, @company.deliveries.count
    assert_equal "00001", @company.deliveries.first.external_code
    assert_equal "000099", @company.deliveries.first.remito_number
    assert_equal BigDecimal("1234.50"), @company.deliveries.first.amount_to_collect

    parsed = File.open(Rails.root.join("test/fixtures/files/entregas.xlsx"), "rb") do |io|
      Imports::ParseDeliveries.new(io: io, filename: "entregas.xlsx").call
    end
    assert_equal %w[00001 00002], parsed.map { |entry| entry[:data]["external_code"] }
    assert_equal %w[000099 000100], parsed.map { |entry| entry[:data]["remito_number"] }
    repeated = batch(row(code: "00001", remito: "000099", amount: "1234,50"), row(code: "00002", customer: "C-002", remito: "000100"))
    assert_equal %w[duplicate ready], repeated.rows.order(:row_number).pluck(:status)
    Imports::CommitDeliveries.new(batch: repeated).call
    assert_equal 2, @company.deliveries.count
    assert_equal 1, repeated.reload.duplicate_count
  end

  test "la planilla admite bultos e importe vacíos con identidad por remito" do
    csv = "Código cliente;Número remito;Fecha entrega;Bultos;Importe a cobrar\nC-001;R-SIMPLE;#{Date.current.strftime('%d/%m/%Y')};;\n"
    upload = Rack::Test::UploadedFile.new(StringIO.new(csv), "text/csv", original_filename: "simple.csv")
    post admin_delivery_imports_path, params: { file: upload }
    item = @company.delivery_imports.last
    assert_equal "ready", item.rows.first.status
    post commit_admin_delivery_import_path(item)
    delivery = @company.deliveries.last
    assert_nil delivery.external_code
    assert_equal 0, delivery.packages_count
    assert_nil delivery.amount_to_collect
    assert_equal "R-SIMPLE", delivery.remito_number
  end

  test "subida XLSX válida confirma dos entregas" do
    upload = Rack::Test::UploadedFile.new(Rails.root.join("test/fixtures/files/entregas.xlsx"),
      "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet")
    post admin_delivery_imports_path, params: { file: upload }
    assert_response :redirect
    item = @company.delivery_imports.last
    assert_equal 2, item.rows.where(status: "ready").count
    post commit_admin_delivery_import_path(item)
    assert_equal 2, @company.deliveries.count
    assert_equal "000099", @company.deliveries.find_by!(external_code: "00001").remito_number
  end

  test "cliente ajeno, encabezado inválido y filas ambiguas quedan fuera" do
    assert_raises(ArgumentError) do
      Imports::ParseDeliveries.new(io: StringIO.new("Cliente;Bultos\nUno;2\n"), filename: "mal.csv").call
    end
    item = batch(row(code: "E-1", customer: "X-001"), row(code: "E-1", customer: "C-001"))
    assert_equal %w[invalid ready], item.rows.order(:row_number).pluck(:status)
    assert_raises(Imports::CommitDeliveries::UnresolvedRows) { Imports::CommitDeliveries.new(batch: item).call }
    assert_equal 0, @company.deliveries.count
    first = item.rows.first
    first.update!(excluded: true)
    Imports::CommitDeliveries.new(batch: item).call
    assert_equal 1, @company.deliveries.count
    assert_empty @other_customer.reload.stops
  end

  test "sin código de cliente se puede elegir uno propio y corregir una fila" do
    item = batch(row(code: "E-1", customer: "DESCONOCIDO"))
    assert_equal "invalid", item.rows.first.status
    patch update_row_admin_delivery_import_path(item, row_id: item.rows.first.id), params: {
      row: { customer_id: @other_customer.id, data: { customer_code: "X-001" } }
    }
    assert_equal "invalid", item.rows.first.reload.status
    patch update_row_admin_delivery_import_path(item, row_id: item.rows.first.id), params: {
      row: { customer_id: @customers.first.id, data: { customer_code: "C-001" } }
    }
    assert_equal "ready", item.rows.first.reload.status
    post commit_admin_delivery_import_path(item)
    assert_equal @customers.first.id, @company.deliveries.first.customer_id
  end

  test "nombres ambiguos y remito manual previo requieren conciliación" do
    @company.customers.create!(name: @customers.first.name, external_code: "C-OTRA", street: "Otra",
      locality: @locality, latitude: -34.75, longitude: -58.41, location_status: "confirmed")
    ambiguous = batch(row(code: "E-AMB").merge("customer_code" => "", "customer_name" => @customers.first.name))
    assert_equal "invalid", ambiguous.rows.first.status
    assert_match(/varios clientes/, ambiguous.rows.first.message)
    @company.stops.create!(customer: @customers.first, scheduled_date: Date.current, remito_number: "R-MAN")
    manual = batch(row(code: "E-MAN", remito: "R-MAN"))
    assert_equal "conflict", manual.rows.first.status
    assert_match(/parada manual/, manual.rows.first.message)
  end

  test "un mismo código con remitos distintos en la planilla es conflicto" do
    item = batch(row(code: "E-1", remito: "R-1"), row(code: "E-1", remito: "R-2"))
    assert_equal %w[ready conflict], item.rows.order(:row_number).pluck(:status)
    assert_raises(Imports::CommitDeliveries::UnresolvedRows) { Imports::CommitDeliveries.new(batch: item).call }
    assert_equal 0, @company.deliveries.count
  end

  test "límite de filas y columnas desconocidas se informan" do
    header = "Código entrega;Código cliente;Fecha entrega;Bultos;Remito;Volumen\n"
    file = header + 1_001.times.map { |i| "E#{i};C-001;21/12/2026;1;R#{i};2" }.join("\n")
    assert_raises(ArgumentError) { Imports::ParseDeliveries.new(io: StringIO.new(file), filename: "largo.csv").call }
    assert_equal 1_000, Imports::ParseDeliveries.new(io: StringIO.new(header + file.lines.drop(1).first(1_000).join), filename: "limite.csv").call.size
    parser = Imports::ParseDeliveries.new(io: StringIO.new(header + "E1;C-001;21/12/2026;1;R1;2\n"), filename: "extra.csv")
    assert_equal 1, parser.call.size
    assert_equal [ "Volumen" ], parser.ignored_headers
    aliases = Imports::ParseDeliveries.new(io: StringIO.new("Cod. Entrega;Cod. Cliente;Nro. Remito;Fecha;Cantidad de bultos\nE2;C-002;R2;21/12/2026;3\n"), filename: "alias.csv")
    assert_equal "C-002", aliases.call.first[:data]["customer_code"]
  end

  test "varios remitos comparten parada y una recurrencia existente" do
    date = Date.current
    schedule = @company.customer_schedules.create!(customer: @customers.first, weekday: date.cwday, interval_weeks: 1, starts_on: date)
    recurring = @company.stops.create!(customer: @customers.first, customer_schedule: schedule, scheduled_date: date, packages_count: 10)
    item = batch(row(code: "E-1", remito: "R-1"), row(code: "E-2", remito: "R-2", packages: "3"))
    Imports::CommitDeliveries.new(batch: item).call
    assert_equal 1, @company.stops.count
    assert_equal recurring.id, @company.deliveries.first.stop_id
    assert_equal 5, recurring.reload.packages_count
    assert_nil recurring.remito_number
    assert_equal %w[R-1 R-2], recurring.deliveries.order(:id).pluck(:remito_number)
  end

  test "sin código de entrega el remito se identifica por cliente y fecha" do
    first = batch(row(code: "", remito: "00077"), row(code: "", customer: "C-002", remito: "00077"))
    Imports::CommitDeliveries.new(batch: first).call
    assert_equal 2, @company.deliveries.count
    repeated = batch(row(code: "", remito: "00077"), row(code: "", customer: "C-002", remito: "00077"))
    assert_equal 2, Imports::CommitDeliveries.new(batch: repeated).call[:duplicates]
    next_day = batch(row(code: "", remito: "00077", date: Date.current + 1))
    Imports::CommitDeliveries.new(batch: next_day).call
    assert_equal 3, @company.deliveries.count
  end

  test "agregar luego un código externo al mismo remito exige autorización y conserva identidad" do
    Imports::CommitDeliveries.new(batch: batch(row(code: "", remito: "R-ORIG"))).call
    original = @company.deliveries.first
    item = batch(row(code: "E-NUEVO", remito: "R-ORIG"))
    assert_equal "conflict", item.rows.first.status
    item.rows.first.update!(update_existing: true)
    assert_equal 1, Imports::CommitDeliveries.new(batch: item).call[:updated]
    assert_equal 1, @company.deliveries.count
    assert_equal original.id, @company.deliveries.find_by!(external_code: "E-NUEVO").id
  end

  test "actualizar pendiente exige permiso y una cerrada no se modifica" do
    Imports::CommitDeliveries.new(batch: batch(row(code: "E-1"))).call
    delivery = @company.deliveries.first
    changed = batch(row(code: "E-1", packages: "4"))
    assert_equal "conflict", changed.rows.first.status
    changed.rows.first.update!(update_existing: true)
    Imports::CommitDeliveries.new(batch: changed).call
    assert_equal 4, delivery.reload.packages_count
    shifted = batch(row(code: "E-1", date: Date.current + 1))
    shifted.rows.first.update!(update_existing: true)
    assert_equal "conflict", Imports::ReviewDeliveries.new(batch: shifted).call.first.status
    delivery.stop.update!(status: "delivered", completed_at: Time.current, closed_by: @driver)
    later = batch(row(code: "E-1", packages: "8"))
    assert_equal "duplicate", later.rows.first.status
    Imports::CommitDeliveries.new(batch: later).call
    assert_equal 4, delivery.reload.packages_count
    assert_equal "delivered", delivery.stop.reload.status
  end

  test "reimportar una visita omitida no la reactiva" do
    Imports::CommitDeliveries.new(batch: batch(row(code: "E-SKIP"))).call
    delivery = @company.deliveries.find_by!(external_code: "E-SKIP")
    delivery.stop.update!(status: "skipped")
    item = batch(row(code: "E-SKIP", packages: "9"))
    assert_equal "duplicate", item.rows.first.status
    Imports::CommitDeliveries.new(batch: item).call
    assert_equal "skipped", delivery.stop.reload.status
    assert_equal 2, delivery.reload.packages_count
  end

  test "bandeja, asignación y exportación quedan aisladas por empresa" do
    Imports::CommitDeliveries.new(batch: batch(row(code: "E-1"), row(code: "E-2", customer: "C-002", remito: "R-2"))).call
    route = @company.delivery_routes.create!(scheduled_date: Date.current, driver: @driver, vehicle: @vehicle)
    get admin_deliveries_path(date: Date.current)
    assert_response :success
    assert_select "table tbody tr", 2
    patch bulk_assign_admin_deliveries_path(date: Date.current), params: { delivery_route_id: route.id, delivery_ids: @company.deliveries.pluck(:id) }
    assert_equal 2, route.stops.count
    get admin_deliveries_path(date: Date.current, driver_id: @driver.id, vehicle_id: @vehicle.id, status: "assigned")
    assert_response :success
    assert_select "table tbody tr", 2
    route.stops.first.update!(status: "delivered", completed_at: Time.current, closed_by: @driver,
      collected_amount: 123.50, payment_method: "cash")
    get export_admin_deliveries_path(from: Date.current, to: Date.current, delivery_route_id: route.id)
    assert_response :success
    assert_includes response.body, "E-1"
    assert_includes response.body, "Entregado"
    assert_includes response.body, "Efectivo"
    assert_not_includes response.body, "X-001"
    get admin_delivery_import_path(@other.delivery_imports.create!(uploaded_by: @other.users.create!(name: "Otro", email_address: "otro-#{SecureRandom.hex(5)}@example.test", password: "password123", role: "admin"), filename: "privado.csv"))
    assert_response :not_found
  end

  test "exportación escapa fórmulas y hoja del chofer muestra cada remito" do
    item = batch(row(code: "E-1", remito: "R-1"), row(code: "E-2", remito: "R-2"))
    item.rows.first.update!(data: item.rows.first.data.merge("notes" => "=SUMA(1;1)"))
    Imports::CommitDeliveries.new(batch: item).call
    stop = @company.stops.first
    route = @company.delivery_routes.create!(scheduled_date: Date.current, driver: @driver, vehicle: @vehicle,
      status: "published", published_at: Time.current)
    stop.update!(delivery_route: route, position: 1)
    get export_admin_deliveries_path(from: Date.current, to: Date.current)
    assert_response :success
    assert_includes response.body, "'=SUMA"
    stop.update!(status: "delivered", collected_amount: 100, payment_method: "cash", completed_at: Time.current)
    get export_admin_deliveries_path(from: Date.current, to: Date.current)
    rows = CSV.parse(response.body.delete_prefix("\uFEFF"), col_sep: ";", headers: true)
    assert_equal [ "No registrado", "No registrado" ], rows.map { |entry| entry["Resultado por remito"] }
    assert_equal [ "100.0", nil ], rows.map { |entry| entry["Cobrado en parada (una vez)"] }
    delete session_path
    post session_path, params: { email_address: @driver.email_address, password: "password123" }
    get driver_today_path(date: Date.current, format: :json)
    assert_response :success
    payload = JSON.parse(response.body)
    assert_equal %w[R-1 R-2], payload.fetch("routes").first.fetch("stops").first.fetch("deliveries").map { |d| d["remito_number"] }
    get admin_deliveries_path(date: Date.current)
    assert_response :redirect
  end

  test "entrega completada en primer intento conserva una sola visita" do
    Imports::CommitDeliveries.new(batch: batch(row(code: "E-PRIMERA", remito: "R-PRIMERA"))).call
    delivery = @company.deliveries.first
    published_route_for(delivery.stop)
    assert_equal "applied", close_visit(delivery.stop, status: "delivered", collected: 120).operation.status
    assert_equal [ delivery.stop_id ], delivery.attempted_stops.pluck(:id)
    assert_equal 1, delivery.delivery_attempts.count
    assert_equal 1, @company.deliveries.count
  end

  test "varios remitos mantienen identidad, historial y cobros sin duplicar tras dos reintentos" do
    Imports::CommitDeliveries.new(batch: batch(row(code: "E-A", remito: "R-A"), row(code: "E-B", remito: "R-B"))).call
    original = @company.stops.first
    original_ids = @company.deliveries.order(:id).pluck(:id)
    published_route_for(original)
    first_id = SecureRandom.uuid
    first = close_visit(original, status: "rescheduled", date: Date.current + 1, collected: 40, operation_id: first_id)
    assert_equal "applied", first.operation.status
    evidence = original.stop_evidences.create!(company: @company, uploaded_by: @driver,
      operation_id: first_id, evidence_uuid: SecureRandom.uuid, kind: "photo",
      file: { io: StringIO.new("\x89PNG\r\n\x1a\nprueba".b), filename: "prueba.png", content_type: "image/png" })
    assert DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: first_id, action: "close_stop", payload: { stop_id: original.id, status: "rescheduled" }
    }).call.idempotent_replay
    assert_equal "conflict", close_visit(original, status: "rescheduled", date: Date.current + 1).operation.status
    retry_one = @company.stops.for_date(Date.current + 1).find_by!(customer: @customers.first)
    assert_equal BigDecimal("207"), retry_one.amount_to_collect
    assert_equal original_ids, retry_one.deliveries.order(:id).pluck(:id)
    assert_equal original_ids, original.attempted_deliveries.order(:id).pluck(:id)
    assert_equal "closed", original.reload.failure_reason
    assert_equal original.id, evidence.reload.stop_id
    assert_equal BigDecimal("40"), original.collected_amount
    assert_equal 2, @company.deliveries.count
    assert_equal 4, DeliveryAttempt.count

    unchanged = batch(row(code: "E-A", remito: "R-A"))
    assert_equal "duplicate", unchanged.rows.first.status
    changed = batch(row(code: "E-A", remito: "R-A", packages: "7"))
    assert_equal "conflict", changed.rows.first.status
    note_update = batch(row(code: "E-A", remito: "R-A").merge("notes" => "Confirmar horario"))
    note_update.rows.first.update!(update_existing: true)
    assert_equal 1, Imports::CommitDeliveries.new(batch: note_update).call[:updated]
    assert_equal BigDecimal("207"), retry_one.reload.amount_to_collect
    route = @company.delivery_routes.create!(scheduled_date: retry_one.scheduled_date, driver: @driver,
      vehicle: @vehicle, status: "draft")
    patch bulk_assign_admin_deliveries_path(date: retry_one.scheduled_date), params: {
      delivery_route_id: route.id, delivery_ids: original_ids }
    assert_equal route.id, retry_one.reload.delivery_route_id
    route.update!(status: "published", published_at: Time.current)
    second_retry_date = retry_one.scheduled_date + 1
    travel_to((Date.current + 1).in_time_zone(@company.time_zone).noon) do
      assert_equal "applied", close_visit(retry_one, status: "rescheduled", date: second_retry_date, collected: 10).operation.status
    end
    retry_two = @company.stops.for_date(second_retry_date).find_by!(customer: @customers.first)
    assert_equal BigDecimal("197"), retry_two.amount_to_collect
    published_route_for(retry_two)
    travel_to(second_retry_date.in_time_zone(@company.time_zone).noon) do
      assert_equal "applied", close_visit(retry_two, status: "delivered", collected: 20).operation.status
    end
    assert_equal original_ids, retry_two.deliveries.order(:id).pluck(:id)
    assert_equal 6, DeliveryAttempt.count
    assert_equal [ original.id, retry_one.id, retry_two.id ], @company.deliveries.first.visits_in_order.pluck(:id)
    assert_equal 2, @company.deliveries.count
    completed_reimport = batch(row(code: "E-A", remito: "R-A", packages: "9"))
    assert_equal "duplicate", completed_reimport.rows.first.status
    Imports::CommitDeliveries.new(batch: completed_reimport).call
    assert_equal retry_two.id, @company.deliveries.find_by!(external_code: "E-A").stop_id
    assert_equal 2, @company.deliveries.count

    get export_admin_deliveries_path(from: Date.current + 2, to: Date.current + 2)
    rows = CSV.parse(response.body.delete_prefix("\uFEFF"), col_sep: ";", headers: true)
    assert_equal 2, rows.size
    assert_equal [ "3", "3" ], rows.map { |entry| entry["Intentos"] }
    assert_equal [ "No registrado", "No registrado" ], rows.map { |entry| entry["Resultado por remito"] }
    assert_equal [ "20.0", nil ], rows.map { |entry| entry["Cobrado en parada (una vez)"] }
    assert_match(/40.*10/, rows.first["Cobros anteriores (una vez)"])
    assert_nil rows[rows.size - 1]["Cobros anteriores (una vez)"]
    assert_equal Date.current.iso8601, rows.first["Fecha original"]
    assert_equal (Date.current + 2).iso8601, rows.first["Fecha vigente"]
    get export_admin_deliveries_path(from: Date.current, to: Date.current + 2, view: "visits")
    visit_rows = CSV.parse(response.body.delete_prefix("\uFEFF"), col_sep: ";", headers: true)
    collected = visit_rows.map { |entry| entry["Cobrado en visita"].to_d }.sum
    assert_equal BigDecimal("70"), collected
    assert_equal 3, visit_rows.count { |entry| entry["Cobrado en visita"].present? }
  end

  test "reimportar no rehace saldo bultos ni observaciones de un reintento conciliado" do
    Imports::CommitDeliveries.new(batch: batch(row(code: "E-SALDO", remito: "R-SALDO", amount: "100"))).call
    original = @company.deliveries.find_by!(external_code: "E-SALDO").stop
    published_route_for(original)
    assert_equal "applied", close_visit(original, status: "rescheduled", date: Date.tomorrow, collected: 20).operation.status
    retry_stop = @company.deliveries.find_by!(external_code: "E-SALDO").stop
    retry_stop.update!(amount_to_collect: 60, packages_count: 1, notes: "Saldo revisado por administración")

    notes = batch(row(code: "E-SALDO", remito: "R-SALDO", amount: "100").merge("notes" => "Llamar antes"))
    notes.rows.first.update!(update_existing: true)
    assert_equal 1, Imports::CommitDeliveries.new(batch: notes).call[:updated]
    assert_equal [ BigDecimal("60"), 1, "Saldo revisado por administración" ],
      retry_stop.reload.attributes.values_at("amount_to_collect", "packages_count", "notes")

    changed = batch(row(code: "E-SALDO", remito: "R-SALDO", amount: "120"))
    changed.rows.first.update!(update_existing: true)
    assert_raises(Imports::CommitDeliveries::UnresolvedRows) { Imports::CommitDeliveries.new(batch: changed).call }
    assert_equal BigDecimal("60"), retry_stop.reload.amount_to_collect

    Imports::CommitDeliveries.new(batch: batch(row(code: "E-OTRA", remito: "R-OTRA", date: Date.tomorrow))).call
    assert_not_equal retry_stop.id, @company.deliveries.find_by!(external_code: "E-OTRA").stop_id
    assert_equal "Saldo revisado por administración", retry_stop.reload.notes
  end

  test "corrección histórica bloquea remito trasladado aunque otro siga en la visita" do
    Imports::CommitDeliveries.new(batch: batch(row(code: "E-P1", remito: "R-P1"),
      row(code: "E-P2", remito: "R-P2"))).call
    original = @company.stops.first
    published_route_for(original)
    cause = @company.incident_causes.find_by!(code: "short")
    incident = Incidents::ReportIncident.new(company: @company, actor: @admin, params: {
      delivery_route_id: original.delivery_route_id, stop_id: original.id,
      outcome: "partial", incident_cause_id: cause.id, pending_packages_count: 1
    }).call
    assert incident.success?, incident.error
    chosen = @company.deliveries.find_by!(external_code: "E-P2")
    retry_result = Incidents::RescheduleStop.new(incident: incident.incident, actor: @admin,
      target_date: Date.tomorrow, delivery_ids: [ chosen.id ]).call
    assert retry_result.success?, retry_result.error
    assert original.reload.deliveries.exists?

    patch correct_admin_stop_path(original), params: {
      status: "delivered", reason: "Corrección de visita histórica", collected_amount: "0"
    }
    assert_equal "partially_delivered", original.reload.status
    assert_equal 0, original.delivery_route.delivery_route_events.where(kind: "stop_corrected").count
    assert_includes flash[:alert], "Conciliá"
  end

  test "exportación parcial con remitos separados cuenta el cobro original una sola vez" do
    Imports::CommitDeliveries.new(batch: batch(row(code: "E-P1", remito: "R-P1"),
      row(code: "E-P2", remito: "R-P2"))).call
    original = @company.stops.first
    published_route_for(original)
    cause = @company.incident_causes.find_by!(code: "short")
    incident = Incidents::ReportIncident.new(company: @company, actor: @admin, params: {
      delivery_route_id: original.delivery_route_id, stop_id: original.id,
      outcome: "partial", incident_cause_id: cause.id, pending_packages_count: 1,
      collected_amount: "40", payment_method: "cash"
    }).call
    assert incident.success?, incident.error
    chosen = @company.deliveries.find_by!(external_code: "E-P2")
    retry_result = Incidents::RescheduleStop.new(incident: incident.incident, actor: @admin,
      target_date: Date.tomorrow, delivery_ids: [ chosen.id ], notes: "Queda R-P2").call
    assert retry_result.success?, retry_result.error
    get export_admin_deliveries_path(from: Date.current, to: Date.tomorrow)
    rows = CSV.parse(response.body.delete_prefix("\uFEFF"), col_sep: ";", headers: true)
    assert_equal 2, rows.size
    assert_equal BigDecimal("40"), rows.sum { |entry| entry["Cobrado en parada (una vez)"].to_d }
    assert rows.all? { |entry| entry["Resultado por remito"] == "No registrado" }
    get export_admin_deliveries_path(from: Date.current, to: Date.tomorrow, view: "visits")
    visits = CSV.parse(response.body.delete_prefix("\uFEFF"), col_sep: ";", headers: true)
    assert_equal BigDecimal("40"), visits.sum { |entry| entry["Cobrado en visita"].to_d }
  end

  test "reprogramación histórica sin vínculo no se reconstruye por coincidencia de cliente y fecha" do
    Imports::CommitDeliveries.new(batch: batch(row(code: "E-HIST", remito: "R-HIST"))).call
    delivery = @company.deliveries.first
    old_stop = delivery.stop
    old_stop.update!(status: "rescheduled", rescheduled_to_date: Date.current + 1)
    @company.stops.create!(customer: @customers.first, scheduled_date: Date.current + 1,
      status: "pending", remito_number: "R-HIST")
    assert_equal old_stop.id, delivery.reload.stop_id
    assert_equal [ old_stop.id ], delivery.visits_in_order.pluck(:id)
    get export_admin_deliveries_path(from: Date.current, to: Date.current)
    assert_includes response.body, "Reprogramación sin vínculo: revisar"
    assert_equal 0, @company.deliveries.for_visit_date(Date.current + 1).count
  end

  test "exporta cobros de lunes y martes por visita sin duplicarlos ni asignarlos a un remito" do
    monday = Date.new(2026, 12, 14)
    tuesday = monday + 1
    Imports::CommitDeliveries.new(batch: batch(row(code: "E-PAGO", remito: "R-PAGO", date: monday, amount: "100000"))).call
    delivery = @company.deliveries.find_by!(external_code: "E-PAGO")
    monday_stop = delivery.stop
    published_route_for(monday_stop)
    assert_equal "applied", close_visit(monday_stop, status: "rescheduled", date: tuesday, collected: 30000).operation.status
    tuesday_stop = delivery.reload.stop
    published_route_for(tuesday_stop)
    assert_equal "applied", close_visit(tuesday_stop, status: "delivered", collected: 70000).operation.status

    { monday..monday => [ [ monday.iso8601, "30000.0", monday_stop.id.to_s ] ],
      tuesday..tuesday => [ [ tuesday.iso8601, "70000.0", tuesday_stop.id.to_s ] ],
      monday..tuesday => [ [ monday.iso8601, "30000.0", monday_stop.id.to_s ],
        [ tuesday.iso8601, "70000.0", tuesday_stop.id.to_s ] ] }.each do |period, expected|
      get export_admin_deliveries_path(from: period.begin, to: period.end, view: "visits")
      rows = CSV.parse(response.body.delete_prefix("\uFEFF"), col_sep: ";", headers: true)
      assert_equal expected, rows.map { |entry| [ entry["Fecha de visita"], entry["Cobrado en visita"], entry["ID parada"] ] }
      assert_equal [ "R-PAGO" ] * expected.size, rows.map { |entry| entry["Remitos vinculados"] }
    end

    get export_admin_deliveries_path(from: monday, to: monday)
    assert_equal 0, CSV.parse(response.body.delete_prefix("\uFEFF"), col_sep: ";", headers: true).size
    get export_admin_deliveries_path(from: tuesday, to: tuesday)
    rows = CSV.parse(response.body.delete_prefix("\uFEFF"), col_sep: ";", headers: true)
    assert_equal 1, rows.size
    assert_equal monday.iso8601, rows.first["Fecha original"]
    assert_equal tuesday.iso8601, rows.first["Fecha vigente"]
  end

  test "exportación de visitas incluye remito manual y no repite remito compartido con entregas" do
    manual = @company.stops.create!(customer: @customers.first, scheduled_date: Date.current,
      remito_number: "R-MANUAL", status: "delivered", collected_amount: 1500, payment_method: "cash")
    Imports::CommitDeliveries.new(batch: batch(row(code: "E-MIXTA", remito: "R-COMPARTIDO"))).call
    imported = @company.deliveries.find_by!(external_code: "E-MIXTA").stop
    imported.update!(remito_number: "R-COMPARTIDO")

    get export_admin_deliveries_path(from: Date.current, to: Date.current, view: "visits")
    rows = CSV.parse(response.body.delete_prefix("\uFEFF"), col_sep: ";", headers: true)
    assert_equal 2, rows.size
    by_stop = rows.index_by { |entry| entry["ID parada"] }
    assert_equal "R-MANUAL", by_stop.fetch(manual.id.to_s)["Remitos vinculados"]
    assert_equal "1500.0", by_stop.fetch(manual.id.to_s)["Cobrado en visita"]
    assert_equal "R-COMPARTIDO", by_stop.fetch(imported.id.to_s)["Remitos vinculados"]
  end

  test "dos confirmaciones simultáneas del mismo código producen una sola entrega" do
    first = batch(row(code: "E-COMP", remito: "R-COMP"))
    second = batch(row(code: "E-COMP", remito: "R-COMP"))
    errors = Queue.new
    [ first, second ].map do |item|
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          begin
            Imports::CommitDeliveries.new(batch: item).call
          rescue => error
            errors << error
          end
        end
      end
    end.each(&:join)
    assert_equal 1, @company.deliveries.where(external_code: "E-COMP").count
    assert_equal 1, [ first, second ].sum { |item| item.reload.created_count }
    assert_equal 1, [ first, second ].sum { |item| item.duplicate_count }
    assert errors.empty?, errors.empty? ? "" : errors.pop.message
  end

  test "dos jornadas de 150 entregas y reimportación parcial" do
    147.times do |i|
      @company.customers.create!(name: "Cliente #{i}", external_code: "L-#{format('%03d', i)}",
        street: "Mitre", street_number: (500 + i).to_s, locality: @locality,
        latitude: -34.74, longitude: -58.4, location_status: "confirmed")
    end
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    2.times do |day|
      date = Date.current + day
      entries = 150.times.map do |i|
        code = i < 3 ? "C-#{format('%03d', i + 1)}" : "L-#{format('%03d', i - 3)}"
        row(code: "D#{day}-#{format('%04d', i)}", customer: code, remito: "R#{day}-#{i}", date: date)
      end
      item = batch(*entries)
      assert_equal 150, item.rows.where(status: "ready").count
      result = Imports::CommitDeliveries.new(batch: item).call
      assert_equal 150, result[:created]
      assert_equal 150, @company.deliveries.for_date(date).count
      assert_equal 150, @company.stops.for_date(date).count
    end
    repeats = batch(row(code: "D0-0000", remito: "R0-0"), row(code: "D1-0000", remito: "R1-0", date: Date.current + 1))
    assert_equal 2, Imports::CommitDeliveries.new(batch: repeats).call[:duplicates]
    assert_equal 300, @company.deliveries.count
    Rails.logger.info("Phase3 300 deliveries test: #{(Process.clock_gettime(Process::CLOCK_MONOTONIC) - started).round(3)}s")
  end
end
