require "test_helper"

class DriverBulkVisitsTest < ActionDispatch::IntegrationTest
  setup do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Visitas")
    @company = Company.create!(name: "Agua visitas", province_name: "Buenos Aires", business_type: "water_delivery",
      water_price_20l: 1000, water_price_12l: 600)
    @driver = @company.users.create!(name: "Repartidor", email_address: "bulk-driver@test.com", password: "password123", role: "driver")
    customer = @company.customers.create!(name: "Cliente", street: "Mitre", locality: locality, water_account_opening_known: true)
    @route = @company.delivery_routes.create!(scheduled_date: Date.current, driver: @driver, status: "published")
    @first = @company.stops.create!(customer: customer, delivery_route: @route, scheduled_date: Date.current,
      position: 1, water_planned_20l: 2, water_unit_price_20l: 1000, water_unit_price_12l: 600)
    @last = @company.stops.create!(customer: customer, delivery_route: @route, scheduled_date: Date.current,
      position: 2, water_unit_price_20l: 1000, water_unit_price_12l: 600)
  end

  test "confirmar visitas seleccionadas registra solo el hecho de la visita" do
    id = SecureRandom.uuid
    first = confirm(@first, id: id)
    assert_equal "applied", first.operation.status, first.operation.error_message
    assert_equal "visited", @first.reload.status
    assert_equal "in_progress", @route.reload.status
    assert_equal 0, @first.water_delivered_20l
    assert_equal 0, @company.water_payments.count
    assert_equal 0, @company.water_account_entries.count
    assert_equal 0, @company.water_container_movements.count
    assert confirm(@first, id: id).idempotent_replay
    assert_equal "conflict", confirm(@first).operation.status
    assert_equal "applied", confirm(@last).operation.status
    assert_equal "completed", @route.reload.status
  end

  test "un repaso o cambio de versión impide confirmar la visita" do
    @first.update!(notes: "Cambio de administración")
    stale = confirm(@first, version: "versión anterior")
    assert_equal "conflict", stale.operation.status
    assert_equal "pending", @first.reload.status
    @first.update!(postponed_at: Time.current)
    revisit = confirm(@first)
    assert_equal "conflict", revisit.operation.status
    assert_equal "pending", @first.reload.status
  end

  test "la corrección reabre solo una declaración vigente y sin rendición" do
    assert_equal "applied", confirm(@first).operation.status
    old_version = @first.reload.updated_at.iso8601(6)
    correction = DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: SecureRandom.uuid, action: "reopen_visit",
      payload: { stop_id: @first.id, visit_version: old_version }
    }).call
    assert_equal "applied", correction.operation.status, correction.operation.error_message
    assert_equal "pending", @first.reload.status
    assert_nil @first.completed_at
    assert_equal "rejected", DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: SecureRandom.uuid, action: "reopen_visit",
      payload: { stop_id: @first.id, visit_version: old_version }
    }).call.operation.status
  end

  private

  def confirm(stop, id: SecureRandom.uuid, version: stop.updated_at.iso8601(6))
    DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: id, action: "confirm_visit", payload: { stop_id: stop.id, visit_version: version }
    }).call
  end
end
