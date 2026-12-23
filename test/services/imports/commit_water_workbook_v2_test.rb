require "test_helper"

class Imports::CommitWaterWorkbookV2Test < ActiveSupport::TestCase
  setup do
    @locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Banfield")
    @company = Company.create!(name: "Agua", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 2000, water_price_12l: 1500)
    @admin = @company.users.create!(name: "Admin", email_address: "admin-v2@example.com", role: "admin", password: "password123")
    3.times do |index|
      @company.users.create!(name: "Repartidor #{index + 1}", email_address: "driver-v2-#{index}@example.com", role: "driver", password: "password123")
    end
  end

  test "importa 300 clientes y un reintento no repite escrituras" do
    parsed = fixture
    approval = approve(parsed)
    assert_empty approval.preview.errors
    batch = commit(parsed, approval, "batch-300")
    assert_equal 300, @company.customers.count
    assert_equal 300, CustomerSchedule.where(company: @company).count
    assert_operator CustomerProduct.where(company: @company).count, :>, 0
    assert_operator WaterWorkbookV2Opening.where(company: @company).count, :>, 0
    assert_equal @admin.id, batch.actor_id
    assert_equal 2, batch.contract_version
    approval.preview.products.each do |item|
      product = @company.products.find_by!(external_code: item[:proposed][:external_code])
      assert_equal item[:effective][:price], product.price
      assert_equal item[:effective][:active], product.active
    end
    approval.preview.consumptions.each do |item|
      customer = @company.customers.find_by!(external_code: item[:references][:customer_code])
      product = @company.products.find_by!(external_code: item[:references][:product_code])
      configuration = customer.customer_products.find_by!(product: product)
      assert_equal item[:effective].values_at(:usual_quantity, :special_price), [ configuration.usual_quantity, configuration.special_price ]
    end
    approval.preview.routes.each do |item|
      customer = @company.customers.find_by!(external_code: item[:references][:customer_code])
      schedule = customer.customer_schedules.find_by!(weekday: item[:effective][:weekday])
      assert_equal item[:effective][:interval_weeks], schedule.interval_weeks
      assert_equal item[:effective][:starts_on], schedule.starts_on
    end
    approval.preview.monetary_openings.select { |item| item[:action] == :create }.each do |item|
      customer = @company.customers.find_by!(external_code: item[:references][:customer_code])
      assert_equal item[:effective][:amount], customer.water_account_balance
    end
    ContainerBalances::IntegrityAudit.call(company: @company).each_value { |errors| assert_empty errors }
    StopProductLines::IntegrityAudit.call(company: @company).each_value { |errors| assert_empty errors }
    counts = [ Customer.count, CustomerProduct.count, CustomerSchedule.count, WaterAccountEntry.count, WaterContainerMovement.count, WaterWorkbookV2Opening.count ]
    assert_equal batch.id, commit(parsed, approval, "batch-300").id
    assert_equal counts, [ Customer.count, CustomerProduct.count, CustomerSchedule.count, WaterAccountEntry.count, WaterContainerMovement.count, WaterWorkbookV2Opening.count ]
    fresh = approve(parsed)
    commit(parsed, fresh, "reimport")
    assert_equal counts, [ Customer.count, CustomerProduct.count, CustomerSchedule.count, WaterAccountEntry.count, WaterContainerMovement.count, WaterWorkbookV2Opening.count ]
  end

  test "rechaza datos modificados y revisión desactualizada" do
    parsed = small
    approval = approve(parsed)
    assert_raises(Imports::CommitWaterWorkbookV2::InvalidApproval) do
      Imports::CommitWaterWorkbookV2.new(company: @company, parsed: parsed, actor: @admin, import_key: "forged", approval_reference: "#{approval.reference}x").call
    end
    parsed.clients.first[:data]["Nombre"] = "Otro"
    assert_raises(Imports::CommitWaterWorkbookV2::InvalidApproval) { commit(parsed, approval, "changed") }
    parsed = small
    approval = approve(parsed)
    @company.customers.create!(name: "Casa", external_code: "1", street: "Mitre", locality: @locality)
    assert_raises(Imports::CommitWaterWorkbookV2::InvalidApproval) { commit(parsed, approval, "stale") }
    assert_equal 0, WaterWorkbookV2Import.count
  end

  test "revierte todas las escrituras cuando falla una operación intermedia" do
    parsed = small
    approval = approve(parsed)
    failing_service = Class.new(Imports::CommitWaterWorkbookV2) do
      private

      def save_container_openings(*)
        raise "fallo inyectado"
      end
    end
    assert_raises(RuntimeError) do
      failing_service.new(company: @company, parsed: parsed, actor: @admin, import_key: "rollback", approval_reference: approval.reference).call
    end
    assert_equal 0, Customer.where(company_id: @company.id).count
    assert_equal 0, WaterWorkbookV2Import.where(company_id: @company.id).count
    assert_equal 0, WaterAccountEntry.where(company_id: @company.id).count
  end

  test "rechaza actores ajenos o inactivos y referencias de otra empresa" do
    parsed = small
    approval = approve(parsed)
    @admin.update!(active: false)
    assert_raises(ArgumentError) { commit(parsed, approval, "inactive") }
    @admin.update!(active: true)
    other = Company.create!(name: "Otra", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 2000, water_price_12l: 1500)
    actor = other.users.create!(name: "Otro", email_address: "other-v2@example.com", role: "admin", password: "password123")
    assert_raises(ArgumentError) { Imports::ApproveWaterWorkbookV2.new(company: @company, parsed: parsed, actor: actor).call }
    assert_raises(Imports::CommitWaterWorkbookV2::InvalidApproval) do
      Imports::CommitWaterWorkbookV2.new(company: other, parsed: parsed, actor: actor, import_key: "other", approval_reference: approval.reference).call
    end
  end

  test "una apertura cero se verifica después de actividad sin alterar el saldo" do
    parsed = small
    commit(parsed, approve(parsed), "zero")
    customer = @company.customers.find_by!(external_code: "1")
    assert customer.water_account_opening_known?
    assert_empty customer.water_account_entries
    @company.water_account_entries.create!(customer: customer, actor: @admin, kind: "adjustment", amount: 50, reason: "Ajuste de prueba")
    fresh = approve(parsed)
    assert_equal :unchanged, fresh.preview.monetary_openings.first[:action]
    commit(parsed, fresh, "zero-reimport")
    assert_equal 50, customer.water_account_balance
    assert_equal 1, customer.water_account_entries.count
  end

  test "super administrador queda en auditoría sin atribuir movimientos a un tercero" do
    actor = User.create!(name: "Soporte", email_address: "super-v2@example.com", role: "super_admin", password: "password123")
    parsed = small
    parsed.clients.first[:data]["Deuda inicial"] = 100
    approval = Imports::ApproveWaterWorkbookV2.new(company: @company, parsed: parsed, actor: actor).call
    batch = Imports::CommitWaterWorkbookV2.new(company: @company, parsed: parsed, actor: actor, import_key: "super", approval_reference: approval.reference).call
    assert_equal actor.id, batch.actor_id
    assert_nil @company.water_account_entries.first.actor_id
    assert_equal 100, @company.water_account_entries.first.amount
  end

  test "conserva evidencia de envase histórico cero aun con movimientos posteriores" do
    parsed = small
    parsed.container_types << row("Código tipo de envase" => "E", "Identidad histórica" => "water_20l")
    parsed.opening_containers << row("Código cliente" => "1", "Código tipo de envase" => "E", "Cantidad inicial" => 0)
    commit(parsed, approve(parsed), "container-zero")
    customer = @company.customers.find_by!(external_code: "1")
    assert customer.water_balance_20l_known?
    assert_not customer.water_balance_12l_known?
    Water::AdjustBalance.new(customer: customer, size_liters: 20, new_balance: 2, actor: @admin, reason: "Ajuste de prueba").call
    reapproval = approve(parsed)
    assert_equal :unchanged, reapproval.preview.container_openings.first[:action]
    commit(parsed, reapproval, "container-zero-reimport")
    assert_equal 2, customer.reload.water_balance_20l
    assert_equal 1, customer.water_container_movements.count
    ContainerBalances::IntegrityAudit.call(company: @company).each_value { |errors| assert_empty errors }
  end

  test "rechaza reutilizar un identificador con otros datos" do
    parsed = small
    commit(parsed, approve(parsed), "same-key")
    parsed.clients.first[:data]["Nombre"] = "Nombre corregido"
    assert_raises(Imports::CommitWaterWorkbookV2::InvalidImport) { commit(parsed, approve(parsed), "same-key") }
    assert_equal "Casa", @company.customers.first.name
    commit(parsed, approve(parsed), "corrected")
    assert_equal "Nombre corregido", @company.customers.first.reload.name
  end

  test "al cambiar la recurrencia conserva una ruta publicada y su visita" do
    customer = @company.customers.create!(external_code: "1", name: "Casa", street: "Mitre", locality: @locality, water_account_opening_known: true)
    driver = @company.users.find_by!(name: "Repartidor 1")
    schedule = customer.customer_schedules.create!(company: @company, weekday: 1, starts_on: Date.current, interval_weeks: 1, usual_driver: driver)
    published = @company.delivery_routes.create!(scheduled_date: Date.current, driver: driver, status: "published", departure_time: "08:00", origin_type: "first_stop")
    stop = @company.stops.create!(customer: customer, customer_schedule: schedule, delivery_route: published, scheduled_date: Date.current, status: "delivered", position: 1)
    before_route = published.attributes
    before_stop = stop.attributes
    parsed = small
    parsed.routes << row("Código cliente" => "1", "Repartidor" => "Repartidor 1", "Día de entrega" => "Lunes", "Frecuencia" => "Semanal", "Orden habitual" => 4)
    commit(parsed, approve(parsed), "published")
    assert_equal 4, schedule.reload.usual_order
    assert_equal before_route, published.reload.attributes
    assert_equal before_stop, stop.reload.attributes
  end

  test "protege una ubicación manual y la invalida si cambia el domicilio" do
    customer = @company.customers.create!(external_code: "1", name: "Casa", street: "Mitre", locality: @locality,
      water_account_opening_known: true, latitude: -34.7, longitude: -58.4, location_status: "confirmed", location_manually_confirmed: true)
    parsed = small
    commit(parsed, approve(parsed), "unchanged-address")
    assert customer.reload.location_manually_confirmed?
    parsed.clients.first[:data]["Calle"] = "Otra calle"
    commit(parsed, approve(parsed), "changed-address")
    assert_nil customer.reload.latitude
    assert_nil customer.longitude
    assert_equal "unlocated", customer.location_status
  end

  test "conserva la herencia del repartidor general al actualizar un recorrido" do
    driver = @company.users.find_by!(name: "Repartidor 1")
    customer = @company.customers.create!(external_code: "1", name: "Casa", street: "Mitre", locality: @locality,
      water_account_opening_known: true, usual_driver: driver)
    schedule = customer.customer_schedules.create!(company: @company, weekday: 1, starts_on: Date.current, interval_weeks: 1)
    parsed = small
    parsed.routes << row("Código cliente" => "1", "Día de entrega" => "Lunes", "Orden habitual" => 4)
    commit(parsed, approve(parsed), "inherit-driver")
    assert_nil schedule.reload.usual_driver_id
    assert_equal driver.id, customer.reload.usual_driver_id
    assert_equal 4, schedule.usual_order
  end

  test "registra deuda y crédito sin crear movimientos de cero" do
    parsed = small
    parsed.clients.first[:data]["Deuda inicial"] = 150
    parsed.clients << row("Código cliente" => "2", "Nombre" => "Otra", "Calle" => "Otra", "Localidad" => "Banfield", "Saldo a favor inicial" => 75)
    commit(parsed, approve(parsed), "amounts")
    assert_equal 150, @company.customers.find_by!(external_code: "1").water_account_balance
    assert_equal(-75, @company.customers.find_by!(external_code: "2").water_account_balance)
    assert_equal [ -75, 150 ], @company.water_account_entries.order(:amount).pluck(:amount)
  end

  test "una semanal nueva usa la fecha aprobada incluso si cambia el día" do
    parsed = small
    parsed.routes << row("Código cliente" => "1", "Repartidor" => "Repartidor 1", "Día de entrega" => "Lunes", "Frecuencia" => "Semanal")
    day = Date.new(2026, 12, 23)
    approval = Imports::ApproveWaterWorkbookV2.new(company: @company, parsed: parsed, actor: @admin, reference_date: day).call
    assert_equal day, approval.preview.routes.first[:effective][:starts_on]
    commit(parsed, approval, "weekly")
    assert_equal day, @company.customers.find_by!(external_code: "1").customer_schedules.first.starts_on
  end

  private

  def fixture
    File.open(Rails.root.join("test/fixtures/files/agua_v2_300.xlsx"), "rb") { |io| Imports::ParseWaterWorkbookV2.new(io: io).call }
  end

  def row(data)
    { row_number: 2, data: data, routes: [] }
  end

  def small
    clients = [ row("Código cliente" => "1", "Nombre" => "Casa", "Calle" => "Mitre", "Localidad" => "Banfield", "Deuda inicial" => 0) ]
    Imports::ParseWaterWorkbookV2::Result.new(clients: clients, products: [], container_types: [], usual_consumptions: [], opening_containers: [], routes: [], errors: [])
  end

  def approve(parsed)
    Imports::ApproveWaterWorkbookV2.new(company: @company, parsed: parsed, actor: @admin).call
  end

  def commit(parsed, approval, key)
    Imports::CommitWaterWorkbookV2.new(company: @company, parsed: parsed, actor: @admin, import_key: key, approval_reference: approval.reference).call
  end
end
