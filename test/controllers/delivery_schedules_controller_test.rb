require "test_helper"

class DeliverySchedulesControllerTest < ActionDispatch::IntegrationTest
  setup do
    @company = companies(:one)
    @date = @company.local_date + 1
    sign_in_as users(:one)
  end

  test "editing a recurrence leads to review and explicitly applies it to a selected future order" do
    result = QuickStopCreator.call(user: users(:one), operation_id: SecureRandom.uuid, attributes: {
      customer_id: customers(:one).id, operation_kind: "visit", scheduled_date: @date.iso8601,
      recurring: true, weekdays: [ @date.cwday ] })
    schedule = @company.delivery_schedules.find(result.fetch("schedule_ids").first)
    order = @company.delivery_orders.find(result.fetch("order_id"))
    patch customer_delivery_schedule_path(schedule.customer, schedule), params: { weekdays: [ @date.cwday ],
      delivery_schedule: { notes: "Confirmar recepción" } }
    assert_redirected_to generated_customer_delivery_schedule_path(schedule.customer, schedule)
    assert_nil order.reload.notes
    get generated_customer_delivery_schedule_path(schedule.customer, schedule)
    assert_response :success
    assert_select "input[name='orders[#{order.id}][selected]']"
    assert_select "a[href='#{delivery_order_path(order)}']", text: "Revisar"
    patch apply_generated_customer_delivery_schedule_path(schedule.customer, schedule), params: {
      schedule_revision: GeneratedRecurrenceUpdater.template_revision(company: @company, schedule: schedule.reload),
      orders: { order.id.to_s => { selected: "1", revision: GeneratedRecurrenceUpdater.order_revision(order) } } }
    assert_redirected_to generated_customer_delivery_schedule_path(schedule.customer, schedule)
    assert_equal "Confirmar recepción", order.reload.notes
  end

  test "another company and driver cannot review or update occurrences" do
    schedule = delivery_schedules(:tuesday)
    sign_in_as users(:two)
    get generated_customer_delivery_schedule_path(schedule.customer, schedule)
    assert_response :not_found
    sign_in_as users(:driver)
    get generated_customer_delivery_schedule_path(schedule.customer, schedule)
    assert_response :forbidden
  end
end
