require "test_helper"

class OperationsBulkDispatchTest < ActiveSupport::TestCase
  setup do
    @company = companies(:one)
    @date = @company.local_date
    @source = @company.delivery_runs.new(name: "Origen", scheduled_date: @date, driver: users(:driver), status: :assigned)
    @target = @company.delivery_runs.create!(name: "Destino", scheduled_date: @date, driver: users(:driver), status: :assigned)
    @orders = 2.times.map do
      @company.delivery_orders.create!(customer: customers(:one), scheduled_date: @date,
        delivery_order_items_attributes: [ { description: "Pan", unit: "pack", quantity: 1 } ])
    end
    DeliveryRunPlanner.call(company: @company, delivery_run: @source, order_ids: @orders.map(&:id))
  end

  test "transfers grouped pending orders atomically with audit" do
    items = @orders.map { |order| { id: order.id, revision: OperationsDispatch.revision(order.reload) } }
    assert_difference -> { @company.delivery_dispatch_changes.count }, 2 do
      OperationsBulkDispatch.call(user: users(:one), items: items, target_run_id: @target.id,
        target_revision: @target.updated_at.iso8601(6), date: @date.iso8601, reason: "Rescate")
    end
    assert_equal [ @target.id ], @orders.map { |order| order.reload.delivery_run.id }.uniq
    assert_equal 0, @source.reload.delivery_orders.count
    assert_equal 1, @target.reload.visits.count
  end

  test "stale revision rejects whole batch" do
    items = @orders.map { |order| { id: order.id, revision: OperationsDispatch.revision(order.reload) } }
    @orders.last.update!(notes: "Cambió")
    assert_raises(ArgumentError) do
      OperationsBulkDispatch.call(user: users(:one), items: items, target_run_id: @target.id,
        target_revision: @target.updated_at.iso8601(6), date: @date.iso8601, reason: "Rescate")
    end
    assert_equal [ @source.id ], @orders.map { |order| order.reload.delivery_run.id }.uniq
  end

  test "changed destination rejects entire batch" do
    items = @orders.map { |order| { id: order.id, revision: OperationsDispatch.revision(order.reload) } }
    revision = @target.updated_at.iso8601(6)
    @target.update!(name: "Destino cambiado")
    assert_raises(ArgumentError) do
      OperationsBulkDispatch.call(user: users(:one), items: items, target_run_id: @target.id,
        target_revision: revision, date: @date.iso8601, reason: "Rescate")
    end
    assert_equal [ @source.id ], @orders.map { |order| order.reload.delivery_run.id }.uniq
  end
end
