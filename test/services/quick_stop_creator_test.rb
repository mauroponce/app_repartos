require "test_helper"

class QuickStopCreatorTest < ActiveSupport::TestCase
  setup do
    @company = companies(:one)
    @user = users(:one)
    @date = @company.local_date + 1
  end

  test "new customer and visit without merchandise enter a draft and can be completed" do
    payload = { customer: { name: "Almacén Nuevo", address: "Calle 123", city: "Adrogué" },
      operation_kind: "visit", scheduled_date: @date.iso8601, destination: "new" }
    id = SecureRandom.uuid
    first = QuickStopCreator.call(user: @user, operation_id: id, attributes: payload)
    assert_equal first, QuickStopCreator.call(user: @user, operation_id: id, attributes: payload)
    order = @company.delivery_orders.find(first.fetch("order_id"))
    assert order.visit_kind?
    assert_empty order.delivery_order_items
    assert_equal "pending", order.customer.location_verification
    assert_equal 1, order.visit.delivery_run.visits.count
    assert_empty order.visit.delivery_items
    order.visit.update!(status: :completed, confirmed_by: @user)
    assert order.reload.completed?
    assert_equal "no_merchandise", VisitOutcome.call(order.visit)
  end

  test "weekly two day rule creates distinct immutable occurrences and skips omitted date" do
    date = @date
    later_day = (date.cwday % 7) + 1
    payload = { customer_id: customers(:one).id, operation_kind: "delivery", scheduled_date: date.iso8601,
      recurring: true, weekdays: [ date.cwday, later_day ], starts_on: date.iso8601, destination: "unassigned",
      items: [ { description: "Pan", unit: "box", quantity: "2" } ] }
    result = QuickStopCreator.call(user: @user, operation_id: SecureRandom.uuid, attributes: payload)
    assert_equal 2, result.fetch("schedule_ids").size
    group = @company.delivery_schedules.where(id: result.fetch("schedule_ids"))
    assert_equal 1, group.distinct.count(:group_key)
    first = @company.delivery_orders.find(result.fetch("order_id"))
    first.delivery_order_items.first.update!(quantity: 5)
    next_date = date + 1.week
    schedule = group.find_by!(weekday: date.cwday)
    @company.delivery_schedule_exceptions.create!(delivery_schedule: schedule, scheduled_date: next_date)
    assert_no_difference -> { @company.delivery_orders.where(delivery_schedule: schedule, scheduled_date: next_date).count } do
      DeliveryOrderGenerator.call(company: @company, date: next_date)
    end
    assert_equal 5, first.reload.delivery_order_items.first.quantity
    other = DeliveryOrderGenerator.call(company: @company, date: date + 1.day).find { |row| row.delivery_schedule_id == group.find_by!(weekday: later_day).id }
    assert_equal 2, other.delivery_order_items.first.quantity
  end

  test "weekly rule starts on the next selected weekday without an off day order" do
    start = @company.local_date
    payload = { customer_id: customers(:one).id, operation_kind: "visit", scheduled_date: start.iso8601,
      recurring: true, weekdays: [ 2, 4 ], destination: "unassigned" }
    result = QuickStopCreator.call(user: @user, operation_id: SecureRandom.uuid, attributes: payload)
    expected = (0..6).map { |offset| start + offset }.find { |date| date.cwday.in?([ 2, 4 ]) }
    assert_equal expected.iso8601, result.fetch("scheduled_date")
    assert_equal expected, @company.delivery_orders.find(result.fetch("order_id")).scheduled_date
    assert_equal 1, @company.delivery_orders.where(customer: customers(:one), scheduled_date: expected).where.not(delivery_schedule_id: nil).count
    assert_no_difference -> { @company.delivery_orders.where(delivery_schedule_id: result.fetch("schedule_ids"), scheduled_date: expected).count } do
      2.times { DeliveryOrderGenerator.call(company: @company, date: expected) }
    end
    ending = payload.merge(ends_on: (expected - 1.day).iso8601)
    assert_raises(ArgumentError) { QuickStopCreator.call(user: @user, operation_id: SecureRandom.uuid, attributes: ending) }
  end

  test "existing customer gets a delivery tomorrow in a compatible draft without a second customer" do
    customer = customers(:one)
    run = @company.delivery_runs.create!(name: "Mañana", scheduled_date: @date, status: :draft)
    payload = { customer_id: customer.id, operation_kind: "delivery", scheduled_date: @date.iso8601,
      destination: run.id.to_s, run_revision: run.updated_at.iso8601(6),
      items: [ { description: "Cajón", unit: "box", quantity: "3" } ] }
    assert_no_difference "Customer.count" do
      result = QuickStopCreator.call(user: @user, operation_id: SecureRandom.uuid, attributes: payload)
      order = @company.delivery_orders.find(result.fetch("order_id"))
      assert_equal customer.id, order.customer_id
      assert_equal run.id, order.visit.delivery_run_id
      assert_equal 3, order.delivery_order_items.first.quantity
    end
    assert run.reload.draft?
  end

  test "normalized duplicate blocks accidental new customer but permits another business at same address" do
    existing = customers(:one)
    payload = { customer: { name: existing.name.upcase, address: " #{existing.address} ", city: existing.city },
      operation_kind: "visit", scheduled_date: @date.iso8601 }
    assert_raises(QuickStopCreator::DuplicateCustomer) { QuickStopCreator.call(user: @user, operation_id: SecureRandom.uuid, attributes: payload) }
    payload[:customer][:name] = "Otro comercio"
    result = QuickStopCreator.call(user: @user, operation_id: SecureRandom.uuid, attributes: payload)
    assert_not_equal existing.id, result.fetch("customer_id")
  end

  test "inactive customer cannot receive a quick stop until explicitly reactivated" do
    customer = customers(:inactive)
    payload = { customer_id: customer.id, operation_kind: "visit", scheduled_date: @date.iso8601 }
    assert_no_difference "DeliveryOrder.count" do
      error = assert_raises(ArgumentError) { QuickStopCreator.call(user: @user, operation_id: SecureRandom.uuid, attributes: payload) }
      assert_match(/inactivo/, error.message)
    end
    customer.update!(status: :active)
    result = QuickStopCreator.call(user: @user, operation_id: SecureRandom.uuid, attributes: payload)
    assert_equal customer.id, result.fetch("customer_id")
  end
end
