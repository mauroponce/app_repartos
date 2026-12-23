require "test_helper"

class Imports::WaterWorkbookPersistenceTest < ActiveSupport::TestCase
  setup do
    @locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Banfield")
    @company = Company.create!(name: "Agua", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 1000, water_price_12l: 800)
    @admin = @company.users.create!(name: "Admin", email_address: "batch@test.local", password: "password123", role: "admin")
    @ana = @company.users.create!(name: "Ana", email_address: "ana@test.local", password: "password123", role: "driver", active: true)
    @luis = @company.users.create!(name: "Luis", email_address: "luis@test.local", password: "password123", role: "driver", active: true)
  end

  test "crea cartera, conserva recorridos por día y reimporta sin duplicar aperturas" do
    parsed = build_parsed([ client("001", "Casa", debt: 500, initial: 3) ],
      [ route("001", "Ana", "lunes", "semanal", nil, 1), route("001", "Luis", "miércoles", "quincenal", Date.new(2026, 12, 30), 4) ])
    preview = review(parsed)
    assert_empty preview.errors
    assert_equal [ :create ], preview.clients.map { |item| item[:action] }
    assert_no_difference "Customer.count" do
      assert_empty review(parsed).errors
    end
    commit(parsed)
    customer = @company.customers.find_by!(external_code: "001")
    assert_equal 500, customer.water_account_balance
    assert_equal 3, customer.water_balance_20l
    schedules = customer.customer_schedules.order(:weekday).to_a
    assert_equal [ @ana.id, @luis.id ], schedules.map(&:usual_driver_id)
    assert_equal [ 1, 4 ], schedules.map(&:usual_order)
    assert_equal [ 1, 2 ], schedules.map(&:interval_weeks)
    assert schedules.last.occurs_on?(Date.new(2026, 12, 30))
    assert_not schedules.last.occurs_on?(Date.new(2027, 1, 6))
    assert_equal [ :update ], review(parsed).clients.map { |item| item[:action] }
    assert_no_difference [ "Customer.count", "CustomerSchedule.count", "WaterContainerMovement.count", "WaterAccountEntry.count" ] do
      commit(parsed)
    end
  end

  test "importación conserva sincronizada la cantidad habitual" do
    row = client("1", "Casa")
    row[:data]["Bidones habituales 20 L"] = 3
    parsed = build_parsed([ row ], [])
    commit(parsed)
    customer = @company.customers.find_by!(external_code: "1")
    entry = customer.customer_products.joins(:product).find_by!(products: { historical_key: "water_20l" })
    assert_equal 3, entry.usual_quantity
    entry.update!(special_price: 0)
    row[:data]["Bidones habituales 20 L"] = 1
    commit(parsed)
    assert_equal 1, customer.reload.water_usual_20l
    assert_equal 1, entry.reload.usual_quantity
    assert_equal 0, entry.special_price
    assert_equal 1, customer.customer_products.count
  end

  test "rechaza localidad y repartidores ajenos, inactivos y ambiguos" do
    other = Company.create!(name: "Otra", province_name: "Buenos Aires")
    other.users.create!(name: "Ajeno", email_address: "ajeno@test.local", password: "password123", role: "driver", active: true)
    @company.users.create!(name: "Inactivo", email_address: "inactive@test.local", password: "password123", role: "driver", active: false)
    @company.users.create!(name: "ANA", email_address: "ana2@test.local", password: "password123", role: "driver", active: true)
    client_row = client("001", "Casa")
    client_row[:data]["Localidad"] = "Córdoba"
    parsed = build_parsed([ client_row ], [ route("001", "Ajeno", "lunes", "semanal", nil, 1),
      route("001", "Inactivo", "martes", "semanal", nil, 1), route("001", "Ana", "miércoles", "semanal", nil, 1) ])
    result = review(parsed)
    assert_equal 4, result.errors.size
    assert_raises(Imports::CommitWaterWorkbook::InvalidPreview) { commit(parsed) }
    assert_equal 0, @company.customers.count
  end

  test "rechaza aperturas incompatibles sin modificar saldos ni movimientos" do
    initial = build_parsed([ client("1", "Casa", debt: 500, initial: 3) ], [])
    commit(initial)
    customer = @company.customers.find_by!(external_code: "1")
    changed = build_parsed([ client("1", "Casa", debt: 600, initial: 4) ], [])
    assert review(changed).errors.any? { |error| error[:column] == "Deuda inicial" }
    assert review(changed).errors.any? { |error| error[:column] == "Envases iniciales 20 L" }
    assert_raises(Imports::CommitWaterWorkbook::InvalidPreview) { commit(changed) }
    assert_equal [ 500, 3 ], [ customer.reload.water_account_balance, customer.water_balance_20l ]
    assert_equal 1, customer.water_account_entries.count
    assert_equal 1, customer.water_container_movements.count
  end

  test "rechaza cantidades para formatos deshabilitados" do
    @company.update!(water_12l_enabled: false)
    row = client("1", "Casa")
    row[:data]["Bidones habituales 12 L"] = 2
    row[:data]["Envases iniciales 12 L"] = 1
    preview = review(build_parsed([ row ], []))
    assert preview.errors.any? { |error| error[:column] == "Bidones habituales 12 L" }
    assert preview.errors.any? { |error| error[:column] == "Envases iniciales 12 L" }
    assert_equal 0, @company.customers.count
  end

  test "ordena por repartidor real y fase quincenal contra recorridos existentes" do
    parsed = build_parsed([ client("1", "A"), client("2", "B") ],
      [ route("1", "Ana", "lunes", "quincenal", Date.new(2026, 12, 28), 1),
        route("2", "Ana", "lunes", "quincenal", Date.new(2027, 1, 4), 1) ])
    assert_empty review(parsed).errors
    commit(parsed)
    third = build_parsed([ client("3", "C") ], [ route("3", "Ana", "lunes", "semanal", nil, 1) ])
    assert review(third).errors.any? { |item| item[:column] == "Orden habitual" }
    assert_raises(Imports::CommitWaterWorkbook::InvalidPreview) { commit(third) }
    assert_equal 2, @company.customers.count
  end

  test "la revisión usa el inicio conservado si la próxima visita mantiene la fase" do
    monday = Date.current.next_occurring(:monday)
    existing = @company.customers.create!(name: "Casa", external_code: "1", street: "Mitre", street_number: "10", locality: @locality)
    existing.customer_schedules.create!(company: @company, weekday: 1, starts_on: monday, interval_weeks: 2,
      usual_driver: @ana, usual_order: 1)
    other = @company.customers.create!(name: "Otra", external_code: "2", street: "Otra", locality: @locality)
    other.customer_schedules.create!(company: @company, weekday: 1, starts_on: monday, ends_on: monday + 7.days,
      interval_weeks: 1, usual_driver: @ana, usual_order: 1)
    parsed = build_parsed([ client("1", "Casa") ], [ route("1", "Ana", "lunes", "quincenal", monday + 28.days, 1) ])
    assert review(parsed).errors.any? { |error| error[:column] == "Orden habitual" }
  end

  test "si falla un cliente durante la confirmación revierte todas las filas y movimientos" do
    parsed = build_parsed([ client("1", "Bien", debt: 500, initial: 2), client("2", "X" * 121) ], [])
    assert_empty review(parsed).errors
    assert_raises(ActiveRecord::RecordInvalid) { commit(parsed) }
    assert_equal 0, @company.customers.count
    assert_equal 0, @company.customer_imports.count
    assert_equal 0, WaterContainerMovement.count
    assert_equal 0, WaterAccountEntry.count
  end

  test "conserva datos omitidos, ubicación confirmada y otros días" do
    customer = @company.customers.create!(name: "Casa", external_code: "1", street: "Mitre", street_number: "10", locality: @locality,
      notes: "Nota previa", address_details: "Piso 1", phone: "123", latitude: -34.7, longitude: -58.4,
      location_status: "confirmed", location_manually_confirmed: true, water_balance_20l_known: false, water_balance_12l_known: false)
    old = customer.customer_schedules.create!(company: @company, weekday: 2, starts_on: Date.current, interval_weeks: 1)
    row = client("1", "Casa")
    row[:data]["Altura"] = nil
    parsed = build_parsed([ row ], [ route("1", "Ana", "lunes", "semanal", nil, nil) ])
    commit(parsed)
    assert_equal [ "10", "123", "Nota previa", "Piso 1" ], customer.reload.attributes.values_at("street_number", "phone", "notes", "address_details")
    assert customer.location_manually_confirmed?
    assert old.reload.active?
    assert_equal 2, customer.customer_schedules.count
  end

  test "no cambia rutas publicadas ni visitas cerradas al modificar una recurrencia" do
    customer = @company.customers.create!(name: "Casa", external_code: "1", street: "Mitre", street_number: "10", locality: @locality)
    schedule = customer.customer_schedules.create!(company: @company, weekday: 1, starts_on: Date.new(2026, 12, 21), interval_weeks: 1, usual_driver: @ana)
    published = @company.delivery_routes.create!(scheduled_date: Date.new(2026, 12, 21), driver: @ana, status: "published", departure_time: "08:00", origin_type: "first_stop")
    stop = @company.stops.create!(customer: customer, customer_schedule: schedule, delivery_route: published,
      scheduled_date: published.scheduled_date, status: "delivered", position: 1)
    before_stop = stop.attributes
    before_route = published.attributes
    parsed = build_parsed([ client("1", "Casa") ], [ route("1", "Luis", "lunes", "semanal", nil, 3) ])
    commit(parsed)
    assert_equal @luis.id, schedule.reload.usual_driver_id
    assert_equal before_stop, stop.reload.attributes
    assert_equal before_route, published.reload.attributes
  end

  test "recurrencia rechaza repartidor ajeno y conserva el respaldo del cliente" do
    customer = @company.customers.create!(name: "Casa", external_code: "1", street: "Mitre", locality: @locality, usual_driver: @ana)
    schedule = customer.customer_schedules.new(company: @company, weekday: 1, starts_on: Date.current)
    assert_equal @ana, schedule.effective_usual_driver
    other = Company.create!(name: "Otra", province_name: "Buenos Aires")
    driver = other.users.create!(name: "Ajeno", email_address: "ajeno-sched@test.local", password: "password123", role: "driver")
    schedule.usual_driver = driver
    assert_not schedule.valid?
    assert schedule.errors[:usual_driver].any?
  end

  test "importa 300 clientes y recurrencias sin llamadas externas" do
    clients = (1..300).map { |i| client(format("%04d", i), "Cliente #{i}") }
    routes = (1..300).map { |i| route(format("%04d", i), "Ana", "lunes", "semanal", nil, i) }
    parsed = build_parsed(clients, routes)
    assert_empty review(parsed).errors
    commit(parsed)
    assert_equal 300, @company.customers.count
    assert_equal 300, @company.customer_schedules.count
  end

  private

  def client(code, name, debt: nil, initial: nil)
    { row_number: code.to_i + 2, data: { "Código cliente" => code, "Nombre" => name, "Calle" => "Mitre", "Altura" => "10",
      "Localidad" => "Banfield", "Deuda inicial" => debt, "Saldo a favor inicial" => nil,
      "Envases iniciales 20 L" => initial, "Envases iniciales 12 L" => nil }, routes: [] }
  end

  def route(code, driver, day, frequency, date, order)
    { row_number: code.to_i + 2, data: { "Código cliente" => code, "Repartidor" => driver, "Día de entrega" => day,
      "Frecuencia" => frequency, "Fecha de próxima visita" => date, "Orden habitual" => order, "Franja horaria" => nil }, routes: [] }
  end

  def build_parsed(clients, routes)
    Imports::ParseWaterWorkbook::Result.new(clients: clients, routes: routes, errors: [])
  end

  def review(parsed)
    Imports::ReviewWaterWorkbook.new(company: @company, parsed: parsed).call
  end

  def commit(parsed)
    Imports::CommitWaterWorkbook.new(company: @company, parsed: parsed, actor: @admin).call
  end
end
