require "test_helper"

class NextWeeklyOccurrenceReviewTest < ActiveSupport::TestCase
  setup do
    @company = companies(:one)
    @driver = users(:driver)
    @monday = @company.local_date
    @monday += 1.day until @monday.monday?
    @following = @monday + 7.days
    customer = @company.customers.create!(name: "Revisión de lunes", address: "Calle 107", city: "Adrogué")
    @schedule = @company.delivery_schedules.create!(
      customer: customer, starts_on: @monday, weekday: 1, operation_kind: "visita_semanal"
    )
    order = generate_order(@monday)
    @run = PlanningPreparation.call(
      user: users(:one), date: @monday, run_id: nil, revision: nil,
      generation_key: SecureRandom.uuid, order_ids: [ order.id ], repeat_weekly: true,
      attributes: { name: "Lunes Sur", driver_id: @driver.id, routing_origin: "open",
        planning_departure: "08:00", routing_return_to_depot: false }
    )
  end

  test "visiting next Monday does not make its own existing draft disappear from the previous Monday" do
    assert_equal @following.iso8601, announced_date
    2.times { WeeklyRouteGenerator.call(company: @company, date: @following) }
    drafts = @company.delivery_runs.where(scheduled_date: @following, status: :draft,
      weekly_route_template_id: @run.weekly_route_template_id)
    assert_equal 1, drafts.count
    assert_equal [ @schedule.id ], drafts.first.delivery_orders.pluck(:delivery_schedule_id)
    assert_not_nil drafts.first.delivery_orders.first.visit_id
    assert_equal @following.iso8601, announced_date
  end

  test "a different route holding the only available order is not the next occurrence of this series" do
    order = generate_order(@following)
    other = @company.delivery_runs.create!(scheduled_date: @following, name: "Otra vuelta",
      status: :draft, driver: @driver, generation_key: SecureRandom.uuid)
    DeliveryRunPlanner.call(company: @company, delivery_run: other, order_ids: [ order.id ])
    assert_equal other.id, order.reload.visit.delivery_run_id
    assert_equal (@following + 7.days).iso8601, announced_date
  end

  test "an explicitly skipped draft must stay skipped after a reload" do
    WeeklyRouteGenerator.call(company: @company, date: @following)
    draft = @company.delivery_runs.find_by!(scheduled_date: @following,
      weekly_route_template_id: @run.weekly_route_template_id, status: :draft)
    WeeklyRouteManagement.remove_draft!(company: @company, run: draft)
    WeeklyRouteGenerator.call(company: @company, date: @following)
    assert draft.reload.cancelled?
    assert_equal (@following + 7.days).iso8601, announced_date
  end

  test "existing next draft opens its exact run and a published one opens follow up" do
    WeeklyRouteGenerator.call(company: @company, date: @following)
    next_run = @company.delivery_runs.find_by!(scheduled_date: @following, weekly_route_template_id: @run.weekly_route_template_id)
    assert_equal @following.iso8601, announced_row[:nextWeeklyDate]
    assert_equal Rails.application.routes.url_helpers.daily_planning_path(date: @following, run_id: next_run.id), announced_row[:nextWeeklyUrl]
    assert_not announced_row[:nextWeeklyPublished]

    next_run.update!(driver: @driver, status: :assigned)
    assert_equal @following.iso8601, announced_row[:nextWeeklyDate]
    assert_equal Rails.application.routes.url_helpers.operations_path(date: @following, run_id: next_run.id), announced_row[:nextWeeklyUrl]
    assert announced_row[:nextWeeklyPublished]
  end

  test "two routes for the same driver keep their next occurrences separate" do
    other_customer = @company.customers.create!(name: "Otra visita de lunes", address: "Calle 108", city: "Adrogué")
    other_schedule = @company.delivery_schedules.create!(customer: other_customer, starts_on: @monday,
      weekday: 1, operation_kind: "visita_semanal")
    other_order = generate_order_for(other_schedule, @monday)
    other_run = PlanningPreparation.call(user: users(:one), date: @monday, run_id: nil, revision: nil,
      generation_key: SecureRandom.uuid, order_ids: [ other_order.id ], repeat_weekly: true,
      attributes: { name: "Lunes Norte", driver_id: @driver.id, routing_origin: "open",
        planning_departure: "09:00", routing_return_to_depot: false })
    WeeklyRouteGenerator.call(company: @company, date: @following)
    next_run = @company.delivery_runs.find_by!(scheduled_date: @following, weekly_route_template_id: @run.weekly_route_template_id)
    other_next = @company.delivery_runs.find_by!(scheduled_date: @following, weekly_route_template_id: other_run.weekly_route_template_id)
    assert_not_equal next_run.id, other_next.id
    assert_equal Rails.application.routes.url_helpers.daily_planning_path(date: @following, run_id: next_run.id), announced_row[:nextWeeklyUrl]
    assert_equal Rails.application.routes.url_helpers.daily_planning_path(date: @following, run_id: other_next.id), announced_row_for(other_run)[:nextWeeklyUrl]
  end

  private

  def generate_order(date)
    generate_order_for(@schedule, date)
  end

  def generate_order_for(schedule, date)
    DeliveryOrderGenerator.call(company: @company, date: date, schedule_ids: [ schedule.id ])
    @company.delivery_orders.find_by!(scheduled_date: date, delivery_schedule_id: schedule.id)
  end

  def announced_date
    announced_row.fetch(:nextWeeklyDate)
  end

  def announced_row
    announced_row_for(@run)
  end

  def announced_row_for(run)
    snapshot = OperationsSnapshot.new(company: @company, date: @monday)
    workspace = PlanningWorkspace.new(snapshot: snapshot, drivers: [ @driver ], vehicles: [], preparing: false)
    workspace.as_json.fetch(:runs).find { |row| row[:id] == run.id.to_s }
  end
end
