require "test_helper"

class OperationsClosureReschedulerTest < ActiveSupport::TestCase
  setup do
    @company = companies(:one)
    @date = @company.local_date
    @orders = 2.times.map do
      @company.delivery_orders.create!(customer: customers(:one), scheduled_date: @date,
        delivery_order_items_attributes: [ { description: "Caja", unit: "box", quantity: 2 } ])
    end
  end

  test "moves pending orders atomically with dispatch history and rejects stale batch" do
    items = @orders.map { |order| { id: order.id, revision: OperationsDispatch.revision(order) } }
    @orders.last.update!(notes: "Otra sesión")
    assert_raises(ArgumentError) do
      OperationsClosureRescheduler.call(user: users(:one), items: items, date: (@date + 1).iso8601, reason: "Reintento")
    end
    assert_equal [ @date ], @orders.map { |order| order.reload.scheduled_date }.uniq
    items = @orders.map { |order| { id: order.id, revision: OperationsDispatch.revision(order) } }
    assert_difference -> { @company.delivery_dispatch_changes.count }, 2 do
      OperationsClosureRescheduler.call(user: users(:one), items: items, date: (@date + 1).iso8601, reason: "Sin resultado confirmado")
    end
    assert_equal [ @date + 1 ], @orders.map { |order| order.reload.scheduled_date }.uniq
    assert @orders.all?(&:pending?)
  end

  test "partial delivery creates a linked retry with remaining quantity and an authored change" do
    original = @orders.first
    run = @company.delivery_runs.new(name: "Ruta parcial", scheduled_date: @date, driver: users(:driver), status: :draft)
    DeliveryRunPlanner.call(company: @company, delivery_run: run, order_ids: [ original.id ])
    RoutePublication.use_manual!(user: users(:one), run: run)
    visit = original.reload.visit
    visit.delivery_items.first.update!(delivered_quantity: 1)
    visit.update!(status: :completed, confirmed_by: users(:driver), confirmed_at: Time.current, failure_reason: "shortage")
    assert_equal "partial", original.reload.fulfillment_result

    assert_difference -> { @company.delivery_dispatch_changes.count }, 1 do
      OperationsClosureRescheduler.call(user: users(:one), items: [ { id: original.id, revision: OperationsDispatch.revision(original) } ],
        date: (@date + 1).iso8601, reason: "Completar faltante")
    end
    retry_order = original.reload.rescheduled_order
    assert_equal 1, retry_order.delivery_order_items.sum(:quantity)
    assert_equal "partial", original.fulfillment_result
    assert_equal users(:one), @company.delivery_dispatch_changes.last.user
    assert_equal retry_order.id, @company.delivery_dispatch_changes.last.after_data.fetch("retry_order_id")
  end

  test "a previous day partial and a pending order move together without duplicating the delivered quantity" do
    original, pending = @orders
    run = @company.delivery_runs.new(name: "Ruta de ayer", scheduled_date: @date, driver: users(:driver), status: :draft)
    DeliveryRunPlanner.call(company: @company, delivery_run: run, order_ids: [ original.id ])
    RoutePublication.use_manual!(user: users(:one), run: run)
    visit = original.reload.visit
    visit.delivery_items.first.update!(delivered_quantity: 1)
    visit.update!(status: :completed, confirmed_by: users(:driver), confirmed_at: Time.current, failure_reason: "shortage")

    travel_to((@date + 1).in_time_zone(@company.time_zone).change(hour: 12)) do
      items = [ original, pending ].map { |order| { id: order.id, revision: OperationsDispatch.revision(order.reload) } }
      result = OperationsClosureRescheduler.call(user: users(:one), items: items, date: (@date + 2).iso8601, reason: "Cierre revisado")
      assert_equal 2, result.size
      assert_equal 1, original.reload.rescheduled_order.delivery_order_items.sum(:quantity)
      assert_equal "partial", original.fulfillment_result
      assert_equal @date + 2, pending.reload.scheduled_date
      assert_equal 1, @company.delivery_orders.where(rescheduled_from_id: original.id).count
      assert_raises(ArgumentError) do
        OperationsClosureRescheduler.call(user: users(:one), items: items, date: (@date + 2).iso8601, reason: "Duplicado")
      end
    end
  end
end
