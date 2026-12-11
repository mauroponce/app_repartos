require "test_helper"

class OperatingDataControllerTest < ActionDispatch::IntegrationTest
  setup do
    @company = companies(:one)
    @order = @company.delivery_orders.create!(customer: customers(:one), scheduled_date: @company.local_date,
      delivery_order_items_attributes: [ { product: products(:bread), quantity: 10 } ])
    @run = @company.delivery_runs.new(name: "Datos", scheduled_date: @company.local_date, driver: users(:driver), status: :assigned)
    DeliveryRunPlanner.call(company: @company, delivery_run: @run, order_ids: [ @order.id ])
    sign_in_as users(:one)
  end

  test "manager partial confirmation requires a structured reason and records the server clock" do
    visit = @order.reload.visit
    values = { status: "completed", receipt_version: 1,
      delivery_items_attributes: [ { id: visit.delivery_items.first.id, delivered_quantity: 4 } ] }
    patch delivery_run_visit_path(@run, visit), params: { visit: values }
    assert_response :unprocessable_entity
    assert visit.reload.pending?
    patch delivery_run_visit_path(@run, visit), params: { visit: values.merge(failure_reason: "shortage") }
    assert_redirected_to delivery_run_path(@run)
    assert_equal "server", visit.reload.recorded_at_source
    assert_not_nil visit.recorded_at
    assert @order.reload.closed?
    assert_not @order.fully_delivered?
    event = @company.delivery_status_events.where(visit_id: visit.id, to_status: "completed").sole
    assert_nil event.client_occurred_at
    assert_equal users(:one).id, event.user_id
  end
end
