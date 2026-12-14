require "test_helper"

class WeeklyRouteManagementTest < ActiveSupport::TestCase
  setup do
    @company = companies(:one)
    @manager = users(:one)
    @camila = users(:driver)
    @date = @company.local_date
    @date += 1.day until @date.cwday == 1
    @schedule = @company.delivery_schedules.create!(customer: customers(:one), weekday: 1,
      starts_on: @date, operation_kind: "visita_semanal")
    @order = DeliveryOrderGenerator.call(company: @company, date: @date).find { |order| order.delivery_schedule_id == @schedule.id }
  end

  def save(run: nil, driver: @camila, repeat: true, scope: nil)
    PlanningPreparation.call(user: @manager, date: run&.scheduled_date || @date, run_id: run&.id,
      revision: run&.updated_at&.iso8601(6), generation_key: SecureRandom.uuid,
      order_ids: run ? run.delivery_orders.pluck(:id) : [ @order.id ], repeat_weekly: repeat, change_scope: scope,
      attributes: { name: "Vuelta habitual", driver_id: driver.id, vehicle_id: nil,
        planning_departure: "08:00", routing_origin: "open", routing_return_to_depot: false })
  end

  test "a saved Monday makes one independent draft next Monday without publishing it" do
    first = save
    assert first.weekly_route_template
    assert_equal [ @schedule.id ], first.weekly_route_template.weekly_route_members.pluck(:delivery_schedule_id)
    next_date = @date + 7.days
    assert_difference -> { @company.delivery_runs.count }, 1 do
      2.times { WeeklyRouteGenerator.call(company: @company, date: next_date) }
    end
    following = @company.delivery_runs.find_by!(generation_key: first.weekly_route_template.generation_key_for(next_date))
    assert following.draft?
    assert_nil following.route_publication
    assert_equal @camila.id, following.driver_id
    assert_equal "Vuelta habitual", following.name
    assert_not following.name_auto?
    assert_equal [ @schedule.id ], following.delivery_orders.pluck(:delivery_schedule_id)
    assert_not_equal first.visits.first.id, following.visits.first.id
    assert_not_equal first.delivery_orders.first.id, following.delivery_orders.first.id
  end

  test "the first manually saved week keeps its UUID and does not regrow a removed stop" do
    other = @company.delivery_schedules.create!(customer: customers(:one), weekday: 1,
      starts_on: @date, operation_kind: "visita_semanal", preferred_time: "11:00")
    second = DeliveryOrderGenerator.call(company: @company, date: @date).find { |order| order.delivery_schedule_id == other.id }
    first = PlanningPreparation.call(user: @manager, date: @date, run_id: nil, revision: nil,
      generation_key: SecureRandom.uuid, order_ids: [ @order.id, second.id ], repeat_weekly: true,
      attributes: { driver_id: @camila.id, planning_departure: "08:00", routing_origin: "open", routing_return_to_depot: false })
    assert first.name_auto?
    PlanningPreparation.call(user: @manager, date: @date, run_id: first.id,
      revision: first.reload.updated_at.iso8601(6), generation_key: SecureRandom.uuid,
      order_ids: [ @order.id ], repeat_weekly: true, change_scope: "once",
      attributes: { name: first.name, driver_id: @camila.id, planning_departure: "08:00", routing_origin: "open", routing_return_to_depot: false })
    2.times { WeeklyRouteGenerator.call(company: @company, date: @date) }
    assert_equal 1, @company.delivery_runs.joins(:weekly_route_template).where(scheduled_date: @date,
      weekly_route_templates: { series_key: first.weekly_route_template.series_key }).count
    assert_nil second.reload.visit_id
    next_date = @date + 7.days
    WeeklyRouteGenerator.call(company: @company, date: next_date)
    following = @company.delivery_runs.find_by!(generation_key: first.weekly_route_template.generation_key_for(next_date))
    assert_equal [ @schedule.id, other.id ].sort, following.delivery_orders.pluck(:delivery_schedule_id).sort
    assert_equal DeliveryRun.automatic_name(driver: @camila, date: next_date), following.name
    assert following.name_auto?
  end

  test "editing an intermediate week preserves the later explicit version" do
    first = save
    lucas = @company.users.create!(name: "Lucas", email_address: "lucas-#{SecureRandom.hex(5)}@example.test", password: "Password-test-2026", role: :driver)
    marcos = @company.users.create!(name: "Marcos", email_address: "marcos-#{SecureRandom.hex(5)}@example.test", password: "Password-test-2026", role: :driver)
    second_date = @date + 7.days
    third_date = @date + 14.days
    fourth_date = @date + 21.days
    [ second_date, third_date, fourth_date ].each { |date| WeeklyRouteGenerator.call(company: @company, date: date) }
    second = @company.delivery_runs.find_by!(scheduled_date: second_date, weekly_route_auto: true)
    third = @company.delivery_runs.find_by!(scheduled_date: third_date, weekly_route_auto: true)
    save(run: third, driver: marcos, scope: "future")
    save(run: second, driver: lucas, scope: "future")
    assert_equal @camila.id, first.reload.driver_id
    assert_equal lucas.id, second.reload.driver_id
    assert_equal marcos.id, third.reload.driver_id
    assert_equal marcos.id, @company.delivery_runs.find_by!(scheduled_date: fourth_date, weekly_route_auto: true).driver_id
    versions = @company.weekly_route_templates.where(series_key: first.weekly_route_template.series_key).order(:effective_from)
    assert_equal [ @date, second_date, third_date ], versions.pluck(:effective_from)
    assert_equal [ second_date - 1.day, third_date - 1.day, nil ], versions.pluck(:effective_until)
    assert_match "Desde el", second.weekly_route_warning
  end

  test "one date override and later version preserve the previous weeks" do
    first = save
    lucas = @company.users.create!(name: "Lucas", email_address: "lucas-#{SecureRandom.hex(5)}@example.test", password: "Password-test-2026", role: :driver)
    marcos = @company.users.create!(name: "Marcos", email_address: "marcos-#{SecureRandom.hex(5)}@example.test", password: "Password-test-2026", role: :driver)
    second_date = @date + 7.days
    WeeklyRouteGenerator.call(company: @company, date: second_date)
    second = @company.delivery_runs.find_by!(scheduled_date: second_date, weekly_route_auto: true)
    save(run: second, driver: lucas, scope: "once")
    assert_equal lucas.id, second.reload.driver_id
    third_date = @date + 14.days
    WeeklyRouteGenerator.call(company: @company, date: third_date)
    third = @company.delivery_runs.find_by!(scheduled_date: third_date, weekly_route_auto: true)
    assert_equal @camila.id, third.driver_id
    save(run: third, driver: marcos, scope: "future")
    fourth_date = @date + 21.days
    WeeklyRouteGenerator.call(company: @company, date: fourth_date)
    fourth = @company.delivery_runs.find_by!(scheduled_date: fourth_date, weekly_route_auto: true)
    assert_equal marcos.id, fourth.driver_id
    assert_equal @camila.id, first.reload.driver_id
    assert_equal lucas.id, second.reload.driver_id
    assert_equal 2, @company.weekly_route_templates.where(series_key: first.weekly_route_template.series_key).count
  end

  test "removing a date and stopping the rule free work without recreating published history" do
    first = save
    second_date = @date + 7.days
    WeeklyRouteGenerator.call(company: @company, date: second_date)
    second = @company.delivery_runs.find_by!(scheduled_date: second_date, weekly_route_auto: true)
    WeeklyRouteManagement.remove_draft!(company: @company, run: second)
    assert_nil @company.delivery_orders.find_by!(scheduled_date: second_date, delivery_schedule: @schedule).visit_id
    2.times { WeeklyRouteGenerator.call(company: @company, date: second_date) }
    assert second.reload.cancelled?
    WeeklyRouteManagement.stop!(company: @company, run: first, from: @date + 14.days)
    WeeklyRouteGenerator.call(company: @company, date: @date + 14.days)
    assert_nil @company.delivery_runs.find_by(scheduled_date: @date + 14.days, weekly_route_template_id: first.weekly_route_template_id)
    assert first.reload.draft?
  end

  test "review announces the next real weekly occurrence after a skipped date" do
    first = save
    company = @company
    company.weekly_route_exceptions.create!(series_key: first.weekly_route_template.series_key,
      scheduled_date: @date + 7.days, kind: "skip")
    workspace = PlanningWorkspace.new(snapshot: OperationsSnapshot.new(company: company, date: @date),
      drivers: [ @camila ], vehicles: [], preparing: false).as_json
    assert_equal (@date + 14.days).iso8601, workspace.fetch(:runs).find { |row| row[:id] == first.id.to_s }[:nextWeeklyDate]
  end

  test "review skips fully omitted dates and inactive customers" do
    first = save
    company = @company
    [ @date + 7.days, @date + 14.days ].each do |date|
      company.delivery_schedule_exceptions.create!(delivery_schedule: @schedule, scheduled_date: date)
    end
    workspace = -> { PlanningWorkspace.new(snapshot: OperationsSnapshot.new(company: company, date: @date),
      drivers: [ @camila ], vehicles: [], preparing: false).as_json }
    assert_equal (@date + 21.days).iso8601, workspace.call.fetch(:runs).find { |row| row[:id] == first.id.to_s }[:nextWeeklyDate]
    @schedule.customer.update!(status: :inactive)
    assert_nil workspace.call.fetch(:runs).find { |row| row[:id] == first.id.to_s }[:nextWeeklyDate]
  end

  test "two routes on the same date keep independent next weekly dates" do
    first = save
    customer = @company.customers.create!(name: "Otra zona", address: "Mitre 321", city: "Adrogué")
    schedule = @company.delivery_schedules.create!(customer: customer, weekday: @date.cwday,
      starts_on: @date, operation_kind: "visita_semanal")
    order = DeliveryOrderGenerator.call(company: @company, date: @date).find { |row| row.delivery_schedule_id == schedule.id }
    second = PlanningPreparation.call(user: @manager, date: @date, run_id: nil, revision: nil,
      generation_key: SecureRandom.uuid, order_ids: [ order.id ], repeat_weekly: true,
      attributes: { name: "Otra vuelta", driver_id: @camila.id, planning_departure: "09:00", routing_origin: "open", routing_return_to_depot: false })
    @company.delivery_schedule_exceptions.create!(delivery_schedule: schedule, scheduled_date: @date + 7.days)
    workspace = PlanningWorkspace.new(snapshot: OperationsSnapshot.new(company: @company, date: @date),
      drivers: [ @camila ], vehicles: [], preparing: false).as_json
    dates = workspace.fetch(:runs).index_by { |row| row[:id] }
    assert_equal (@date + 7.days).iso8601, dates.fetch(first.id.to_s)[:nextWeeklyDate]
    assert_equal (@date + 14.days).iso8601, dates.fetch(second.id.to_s)[:nextWeeklyDate]
  end

  test "stopping an older version requires opening the later programmed change" do
    first = save
    later_date = @date + 14.days
    WeeklyRouteGenerator.call(company: @company, date: later_date)
    later = @company.delivery_runs.find_by!(scheduled_date: later_date, weekly_route_auto: true)
    save(run: later, scope: "future")
    error = assert_raises(ArgumentError) { WeeklyRouteManagement.stop!(company: @company, run: first, from: @date + 7.days) }
    assert_match "cambio posterior programado", error.message
    assert @company.weekly_route_exceptions.where(series_key: first.weekly_route_template.series_key, kind: "stop").none?
  end
end
