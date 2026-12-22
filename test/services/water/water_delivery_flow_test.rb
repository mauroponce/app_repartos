require "test_helper"

class Water::WaterDeliveryFlowTest < ActiveSupport::TestCase
  setup do
    @locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Agua Test")
    @company = Company.create!(name: "Agua Test", province_name: "Buenos Aires",
      water_enabled: true, water_price_20l: 4500, water_price_12l: 3000)
    @admin = @company.users.create!(name: "Admin", email_address: "water-admin@test.com", password: "Password123!", role: "admin")
    @driver = @company.users.create!(name: "Repartidor", email_address: "water-driver@test.com", password: "Password123!", role: "driver")
    @customer = @company.customers.create!(name: "Almacén", street: "Mitre", locality: @locality, water_usual_20l: 5)
    Water::AdjustBalance.new(customer: @customer, size_liters: 20, new_balance: 1,
      actor: @admin, reason: "Saldo inicial", kind: "initial").call
    @route = @company.delivery_routes.create!(scheduled_date: Date.new(2026, 12, 22), driver: @driver, status: "published")
    @stop = @company.stops.create!(scheduled_date: @route.scheduled_date, delivery_route: @route,
      customer: @customer, water_planned_20l: 5, water_unit_price_20l: 4500, amount_to_collect: 22500)
  end

  test "partial closure moves containers once and retry carries only missing water" do
    pending_delivery = @company.deliveries.create!(customer: @customer, stop: @stop,
      scheduled_date: @route.scheduled_date, external_code: "AGUA-1", remito_number: "R-AGUA-1", packages_count: 1)
    completed_delivery = @company.deliveries.create!(customer: @customer, stop: @stop,
      scheduled_date: @route.scheduled_date, external_code: "AGUA-2", remito_number: "R-AGUA-2", packages_count: 1)
    operation_id = SecureRandom.uuid
    payload = { stop_id: @stop.id, status: "partially_delivered", water_delivered_20l: 3,
      water_returned_20l: 2, collected_amount: 10000, payment_method: "cash" }
    first = DriverSync::ProcessOperation.new(user: @driver, params: { operation_id:, action: "close_stop", payload: }).call
    replay = DriverSync::ProcessOperation.new(user: @driver, params: { operation_id:, action: "close_stop", payload: }).call

    assert_equal "applied", first.operation.status, first.operation.error_message
    assert replay.idempotent_replay
    assert_equal "partially_delivered", @stop.reload.status
    assert_equal 2, @customer.reload.water_balance_20l
    assert_equal 1, @company.water_container_movements.where(stop: @stop, kind: "closure").count
    assert_equal 3500, @stop.water_delivered_balance.to_i
    assert_equal 9000, @stop.water_pending_value.to_i
    incident = @company.incidents.find_by!(operation_id: operation_id)
    assert_equal "2 bidones de 20 L", incident.pending_merchandise_summary

    result = Incidents::RescheduleStop.new(incident:, actor: @admin,
      target_date: @route.scheduled_date + 1.day, delivery_ids: [ pending_delivery.id ]).call
    assert result.success?, result.error
    assert_equal 2, result.stop.water_planned_20l
    assert_equal 4500, result.stop.water_unit_price_20l.to_i
    assert_equal 9000, result.stop.amount_to_collect.to_i
    assert_equal 10000, @stop.reload.collected_amount.to_i
    assert_equal result.stop.id, pending_delivery.reload.stop_id
    assert_equal @stop.id, completed_delivery.reload.stop_id
    assert_equal [ @stop.id, result.stop.id ], pending_delivery.visits_in_order.pluck(:id)
  end

  test "container conflict retains operation and does not close visit" do
    result = DriverSync::ProcessOperation.new(user: @driver, params: { operation_id: SecureRandom.uuid,
      action: "close_stop", payload: { stop_id: @stop.id, status: "not_delivered",
        water_returned_20l: 2 } }).call
    assert_equal "conflict", result.operation.status
    assert_equal "pending", @stop.reload.status
    assert_equal 1, @customer.reload.water_balance_20l
    assert_equal 0, @company.water_container_movements.where(stop: @stop).count
    assert_equal 2, result.operation.payload["water_returned_20l"]
  end

  test "prepayment on an undelivered water visit reduces retry collection" do
    @stop.update!(collected_amount: 5000, payment_method: "cash")
    assert_equal 22500, @stop.water_pending_value.to_i
    assert_equal 17500, @stop.water_retry_amount.to_i
  end

  test "a full container exchanged for an empty one is recorded with zero net balance" do
    result = DriverSync::ProcessOperation.new(user: @driver, params: { operation_id: SecureRandom.uuid,
      action: "close_stop", payload: { stop_id: @stop.id, status: "partially_delivered",
        water_delivered_20l: 1, water_returned_20l: 1 } }).call
    assert_equal "applied", result.operation.status, result.operation.error_message
    assert_equal 1, @customer.reload.water_balance_20l
    movement = @company.water_container_movements.find_by!(stop: @stop, kind: "closure")
    assert_equal 0, movement.delta
    assert_includes movement.reason, "Entregados: 1; retirados: 1"
  end

  test "balance correction and closure correction keep auditable movements" do
    DriverSync::ProcessOperation.new(user: @driver, params: { operation_id: SecureRandom.uuid,
      action: "close_stop", payload: { stop_id: @stop.id, status: "delivered",
        water_delivered_20l: 5, water_returned_20l: 1 } }).call
    Water::CorrectClosure.new(stop: @stop.reload, actor: @admin, reason: "Se contó otro envase", status: "delivered",
      delivered_20l: 5, delivered_12l: 0, returned_20l: 2, returned_12l: 0).call
    assert_equal 4, @customer.reload.water_balance_20l
    assert_equal %w[initial closure correction], @customer.water_container_movements.order(:id).pluck(:kind)
  end
end
