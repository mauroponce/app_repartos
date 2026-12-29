require "test_helper"

class Water::WaterProfileClosureTest < ActiveSupport::TestCase
  setup do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Cierre Agua")
    @company = Company.create!(name: "Cierre Agua", province_name: "Buenos Aires",
      business_type: "water_delivery", water_price_20l: 5000, water_price_12l: 3000)
    @admin = @company.users.create!(name: "Admin", email_address: "closure-admin@test.com",
      password: "Password123!", role: "admin")
    @customer = @company.customers.create!(name: "Cliente", street: "Mitre", locality: locality)
    @stop = @company.stops.create!(scheduled_date: Date.current, customer: @customer,
      water_planned_20l: 2, water_unit_price_20l: 5000)
  end

  test "estimated quantity can be smaller without pending delivery" do
    closure = Water::ApplyClosure.new(stop: @stop, actor: @admin, sync_operation: nil,
      payload: { "status" => "delivered", "water_delivered_20l" => 1, "water_returned_20l" => 0 })
    closure.validate!
    closure.apply!
    assert_equal 1, @stop.reload.water_delivered_20l
    assert_equal 0, @stop.water_pending_20l
  end

  test "no purchase allows return but creates no pending units" do
    closure = Water::ApplyClosure.new(stop: @stop, actor: @admin, sync_operation: nil,
      payload: { "status" => "no_purchase", "water_returned_20l" => 1 })
    closure.validate!
    closure.apply!
    assert_equal 1, @stop.reload.water_returned_20l
    assert_equal 0, @stop.reload.water_pending_20l
    assert_equal(-1, @customer.water_container_movements.last.delta)
    assert_equal false, @customer.customer_container_balances.last.opening_known?
  end

  test "partial outcome requires explicit pending quantities" do
    invalid = Water::ApplyClosure.new(stop: @stop, actor: @admin, sync_operation: nil,
      payload: { "status" => "partially_delivered", "water_delivered_20l" => 1 })
    assert_raises(Water::ApplyClosure::Conflict) { invalid.validate! }

    valid = Water::ApplyClosure.new(stop: @stop, actor: @admin, sync_operation: nil,
      payload: { "status" => "partially_delivered", "water_delivered_20l" => 1, "water_pending_20l" => 1 })
    valid.validate!
    valid.apply!
    assert_equal 1, @stop.reload.water_pending_20l
  end

  test "known zero keeps an excessive return and marks it for review" do
    ContainerBalances::SetBalance.call(customer: @customer, type: @company.returnable_container_types.find_by!(historical_key: "water_20l"),
      quantity: 0, actor: @admin, reason: "Conteo inicial verificado")
    closure = Water::ApplyClosure.new(stop: @stop, actor: @admin, sync_operation: nil,
      payload: { "status" => "no_purchase", "water_returned_20l" => 2 })
    closure.validate!
    closure.apply!
    balance = @customer.customer_container_balances.find_by!(returnable_container_type: @company.returnable_container_types.find_by!(historical_key: "water_20l"))
    assert_equal 0, balance.reload.quantity
    assert balance.needs_review?
    assert_equal(-2, @stop.water_container_movements.last.delta)
    assert_not @stop.water_container_movements.last.applied_to_balance?
    pending_id = @stop.water_container_movements.last.id
    ContainerBalances::SetBalance.call(customer: @customer, type: balance.returnable_container_type,
      quantity: 0, actor: @admin, reason: "Recuento físico confirmado")
    assert_equal [ 0, false ], [ balance.reload.quantity, balance.needs_review? ]
    assert_equal 0, @customer.water_container_movements.last.delta
    assert_equal pending_id, @customer.water_container_movements.last.physical_count_reference_id
  end
end
