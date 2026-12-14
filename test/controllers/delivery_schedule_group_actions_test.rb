require "test_helper"

class DeliveryScheduleGroupActionsTest < ActionDispatch::IntegrationTest
  setup do
    @company = companies(:one)
    @date = @company.local_date + 1
    sign_in_as users(:one)
    result = QuickStopCreator.call(user: users(:one), operation_id: SecureRandom.uuid, attributes: {
      customer_id: customers(:one).id, operation_kind: "visit", scheduled_date: @date.iso8601,
      recurring: true, weekdays: [ @date.cwday, (@date.cwday % 7) + 1 ], destination: "unassigned" })
    @schedule = @company.delivery_schedules.where(id: result.fetch("schedule_ids")).find_by!(weekday: @date.cwday)
    @order = @company.delivery_orders.find(result.fetch("order_id"))
  end

  test "pause and resume affect both weekdays without changing existing occurrence" do
    post manage_customer_delivery_schedule_path(customers(:one), @schedule), params: { schedule_action: "pause" }
    assert_redirected_to customer_path(customers(:one))
    assert_equal 0, @company.delivery_schedules.where(group_key: @schedule.group_key).active.count
    assert @order.reload.pending?
    post manage_customer_delivery_schedule_path(customers(:one), @schedule), params: { schedule_action: "resume" }
    assert_equal 2, @company.delivery_schedules.where(group_key: @schedule.group_key).active.count
  end

  test "omitting an already materialized future occurrence cancels it and prevents regeneration" do
    post omit_customer_delivery_schedule_path(customers(:one), @schedule), params: { date: @date.iso8601 }
    assert_redirected_to customer_path(customers(:one))
    assert @order.reload.cancelled?
    assert_equal 1, @company.delivery_schedule_exceptions.where(delivery_schedule: @schedule, scheduled_date: @date).count
    assert_no_difference -> { @company.delivery_orders.where(delivery_schedule: @schedule, scheduled_date: @date).count } do
      DeliveryOrderGenerator.call(company: @company, date: @date)
    end
  end

  test "another company cannot manage or omit the recurrence" do
    sign_in_as users(:two)
    post manage_customer_delivery_schedule_path(customers(:one), @schedule), params: { schedule_action: "pause" }
    assert_response :not_found
    post omit_customer_delivery_schedule_path(customers(:one), @schedule), params: { date: @date.iso8601 }
    assert_response :not_found
  end
end
