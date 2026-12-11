require "test_helper"

class HistoricalOperatingDataTest < ActiveSupport::TestCase
  setup do
    @company = companies(:one)
    @driver = users(:driver)
    @product = products(:bread)
    @date = @company.local_date
  end

  def order(**extra)
    @company.delivery_orders.create!({ customer: customers(:one), scheduled_date: @date,
      delivery_order_items_attributes: [ { product: @product, quantity: 10 } ] }.merge(extra))
  end

  def plan(rows)
    run = @company.delivery_runs.new(name: "Datos históricos", scheduled_date: @date, driver: @driver, status: :assigned)
    DeliveryRunPlanner.call(company: @company, delivery_run: run, order_ids: rows.map(&:id))
  end

  test "status events are atomic authored immutable and survive removing a pending stop" do
    original = order
    run = plan([ original ])
    id = original.reload.visit_id
    AuditContext.set(user: users(:one), source: "manager") do
      DeliveryOrderEditor.call(order: original, cancel: true)
    end
    events = @company.delivery_status_events.where(delivery_order_id: original.id).order(:id)
    assert_equal %w[pending cancelled], events.pluck(:to_status)
    assert_equal users(:one).id, events.last.user_id
    assert_equal "pending", events.last.from_status
    assert_not Visit.exists?(id)
    assert @company.delivery_status_events.where(visit_id: id).exists?
    assert_not events.last.update(to_status: "completed")
    assert_raises(ActiveRecord::RecordInvalid) { original.reload.update!(status: :completed) }
    assert_equal 2, events.count
  end
end
