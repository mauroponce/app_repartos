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
    Water::AdjustBalance.new(customer: @customer, size_liters: 20, new_balance: 1,
      actor: @admin, reason: "Apertura", kind: "initial").call
    closure = Water::ApplyClosure.new(stop: @stop, actor: @admin, sync_operation: nil,
      payload: { "status" => "no_purchase", "water_returned_20l" => 1 })
    closure.validate!
    closure.apply!
    assert_equal 0, @customer.reload.water_balance_20l
    assert_equal 0, @stop.reload.water_pending_20l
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
end
