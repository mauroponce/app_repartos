require "test_helper"

class RecurringQuickStopsTest < ActiveSupport::TestCase
  setup do
    @company = companies(:one)
    @date = @company.local_date + 1
  end

  def create_group
    QuickStopCreator.call(user: users(:one), operation_id: SecureRandom.uuid, attributes: {
      customer_id: customers(:one).id, operation_kind: "visit", scheduled_date: @date.iso8601,
      recurring: true, weekdays: [ @date.cwday, (@date.cwday % 7) + 1 ], destination: "unassigned" })
  end

  test "visit recurrence generator is idempotent and job respects tenant" do
    result = create_group
    schedule = @company.delivery_schedules.find(result.fetch("schedule_ids").first)
    date = @date + 1.week
    assert_difference -> { @company.delivery_orders.count }, 1 do
      PrepareRecurringWorkJob.perform_now(@company.id, date.iso8601, 1)
    end
    assert_no_difference "DeliveryOrder.count" do
      2.times { PrepareRecurringWorkJob.perform_now(@company.id, date.iso8601, 1) }
    end
    occurrence = @company.delivery_orders.find_by!(delivery_schedule: schedule, scheduled_date: date)
    assert occurrence.visit_kind?
    assert_empty occurrence.delivery_order_items
    assert_equal @company.id, occurrence.company_id
  end

  test "editing grouped template changes only future materialization and removed weekday stays retired" do
    result = create_group
    first = @company.delivery_schedules.find(result.fetch("schedule_ids").first)
    existing = @company.delivery_orders.find(result.fetch("order_id"))
    DeliveryScheduleGroupEditor.call(company: @company, schedule: first,
      attributes: { notes: "Nueva indicación", active: true }, weekdays: [ first.weekday ])
    assert_nil existing.reload.notes
    retired = @company.delivery_schedules.where(group_key: first.group_key).where.not(id: first.id).first
    assert retired.retired?
    assert_not retired.active?
    DeliveryScheduleGroupEditor.call(company: @company, schedule: first,
      attributes: { active: true }, weekdays: [ first.weekday, retired.weekday ])
    assert retired.reload.active?
    assert_not retired.retired?
    DeliveryScheduleGroupEditor.call(company: @company, schedule: first,
      attributes: { active: true }, weekdays: [ first.weekday ])
    @company.delivery_schedules.where(group_key: first.group_key).current_weekdays.update_all(active: false)
    assert_equal 0, @company.delivery_schedules.where(group_key: first.group_key).applicable_on(@date + 1.week).count
    @company.delivery_schedules.where(group_key: first.group_key).current_weekdays.update_all(active: true)
    assert_not retired.reload.active?
    next_date = @date + 1.week
    DeliveryOrderGenerator.call(company: @company, date: next_date)
    assert_equal "Nueva indicación", @company.delivery_orders.find_by!(delivery_schedule: first, scheduled_date: next_date).notes
  end

  test "completed visit has no merchandise shortage in operations and reports" do
    result = create_group
    order = @company.delivery_orders.find(result.fetch("order_id"))
    run = @company.delivery_runs.create!(name: "Visitas", scheduled_date: @date, status: :draft)
    DeliveryRunPlanner.call(company: @company, delivery_run: run, order_ids: [ order.id ])
    visit = order.reload.visit
    visit.update!(status: :completed, confirmed_by: users(:one))
    snapshot = OperationsSnapshot.new(company: @company, date: @date)
    assert_equal 1, snapshot.counts[:visit_completed]
    assert_equal 0, snapshot.counts[:completed]
    report = DeliveryReports.new(ReportFilter.new(@company, start_on: @date, end_on: @date))
    assert_equal 1, report.counts[:visit_work_completed]
    assert_equal 0, report.counts[:programmed]
    assert_equal 1, report.counts[:visits_no_merchandise]
  end

  test "changing recurring merchandise affects new occurrences but preserves materialized quantities" do
    date = @date
    result = QuickStopCreator.call(user: users(:one), operation_id: SecureRandom.uuid, attributes: {
      customer_id: customers(:one).id, operation_kind: "delivery", scheduled_date: date.iso8601,
      recurring: true, weekdays: [ date.cwday ], items: [ { description: "Cajas", unit: "box", quantity: "2" } ] })
    schedule = @company.delivery_schedules.find(result.fetch("schedule_ids").first)
    current = @company.delivery_orders.find(result.fetch("order_id"))
    template_item = schedule.delivery_schedule_items.first
    DeliveryScheduleGroupEditor.call(company: @company, schedule: schedule,
      attributes: { delivery_schedule_items_attributes: { "0" => { id: template_item.id, quantity: "5" } } },
      weekdays: [ date.cwday ])
    assert_equal 2, current.reload.delivery_order_items.first.quantity
    DeliveryOrderGenerator.call(company: @company, date: date + 1.week)
    future = @company.delivery_orders.find_by!(delivery_schedule: schedule, scheduled_date: date + 1.week)
    assert_equal 5, future.delivery_order_items.first.quantity
  end

  test "a no merchandise occurrence publishes and driver records it without quantities or GPS" do
    date = @company.local_date
    result = QuickStopCreator.call(user: users(:one), operation_id: SecureRandom.uuid, attributes: {
      customer_id: customers(:one).id, operation_kind: "visit", scheduled_date: date.iso8601, destination: "new" })
    run = @company.delivery_runs.find(result.fetch("run_id"))
    run.update!(driver: users(:driver))
    review_key = RoutePublication.review_key(@company.delivery_runs.find(run.id))
    RoutePublication.use_manual!(user: users(:one), run: run, review_key: review_key)
    assert run.reload.assigned?
    assert_equal "manual", run.route_publication.state
    visit = run.visits.first
    proof = DriverWorkSnapshot.issue(user: users(:driver), visit: visit)
    operation = { operation_id: SecureRandom.uuid, visit_id: visit.id, proof: proof, status: "completed",
      recorded_at: Time.current.iso8601, receipt_version: 1, notes: "Comercio visitado", items: [] }
    receipt = DriverOperationSync.call(user: users(:driver), attributes: operation)
    assert receipt.status_synced?, receipt.result.inspect
    assert_equal receipt, DriverOperationSync.call(user: users(:driver), attributes: operation)
    assert visit.reload.completed?
    assert_equal "no_merchandise", VisitOutcome.call(visit)
    assert_equal 0, visit.delivery_items.count
    assert_equal 0, @company.delivery_orders.find(result.fetch("order_id")).reload.load_units
  end
end
