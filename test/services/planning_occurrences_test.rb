require "test_helper"

class PlanningOccurrencesTest < ActiveSupport::TestCase
  setup do
    @company = companies(:one)
    @company.update!(vehicles_enabled: true)
    @schedule = delivery_schedules(:tuesday)
    @schedule.update!(package_count: 4)
    @first = Date.new(2026, 12, 15)
    @second = @first + 7.days
    @driver = users(:driver)
    @vehicle = @company.vehicles.create!(name: "Kangoo", kind: "van", package_capacity: 5)
  end

  test "a month of weekly visits is projected without materializing orders or runs" do
    before = [ DeliveryOrder.count, DeliveryRun.count, Visit.count ]
    query_count = 0
    listener = ->(_name, _start, _finish, _id, payload) do
      query_count += 1 unless payload[:name].in?(%w[SCHEMA CACHE])
    end
    view = nil
    ActiveSupport::Notifications.subscribed(listener, "sql.active_record") do
      view = PlanningOccurrences.new(company: @company, from: @first, to: @first + 34.days)
      view.by_day_and_driver
      view.driver_day(driver_id: @driver.id, date: @first)
    end
    assert_equal before, [ DeliveryOrder.count, DeliveryRun.count, Visit.count ]
    assert_equal 5, view.occurrences.count { |item| item.schedule_ids.include?(@schedule.id) }
    assert_equal view.occurrences.size, view.occurrences.map(&:key).uniq.size
    assert_operator query_count, :<=, 20
    assert_equal 1, view.by_day_and_driver[@first][nil].size
    assert_equal 1, view.unassigned.count { |item| item.date == @first }
  end

  test "unassigned compatible orders count as one visit and resolved orders are excluded" do
    customer = customers(:one)
    first = @company.delivery_orders.create!(customer: customer, scheduled_date: @first,
      operation_kind: "delivery", package_count: 3,
      delivery_order_items_attributes: [ { description: "Caja A", unit: "box", quantity: 3 } ])
    second = @company.delivery_orders.create!(customer: customer, scheduled_date: @first,
      operation_kind: "delivery", package_count: 2,
      delivery_order_items_attributes: [ { description: "Caja B", unit: "box", quantity: 2 } ])
    @company.delivery_orders.create!(customer: customer, scheduled_date: @first,
      operation_kind: "visit", load_units: 0, package_count: 0, time_preference: "morning", status: :cancelled)
    view = PlanningOccurrences.new(company: @company, from: @first, to: @first)
    grouped = view.unassigned.find { |occurrence| occurrence.order_ids.include?(first.id) }
    assert_equal [ first.id, second.id ], grouped.order_ids
    assert_equal 5, grouped.package_count
    assert_equal 1, view.unassigned.count { |occurrence| occurrence.order_ids.intersect?([ first.id, second.id ]) }
    assert view.occurrences.none? { |occurrence| occurrence.time_preference == "morning" && occurrence.order_ids.any? }
  end

  test "compatible projected schedules share one visit and merge with a materialized pending order" do
    second_schedule = @company.delivery_schedules.create!(customer: customers(:one), weekday: 2,
      starts_on: @first, operation_kind: "visita_semanal", time_preference: "preferred",
      preferred_time: @schedule.preferred_time)
    projected = PlanningOccurrences.new(company: @company, from: @first, to: @first)
    assert_equal 1, projected.unassigned.size
    assert_equal [ @schedule.id, second_schedule.id ].sort, projected.unassigned.first.schedule_ids.sort
    assert_equal 4, projected.unassigned.first.package_count

    generated = DeliveryOrderGenerator.call(company: @company, date: @first, schedule_ids: [ @schedule.id ])
    assert generated.any? { |order| order.delivery_schedule_id == @schedule.id }
    mixed = PlanningOccurrences.new(company: @company, from: @first, to: @first)
    assert_equal 1, mixed.unassigned.size
    assert_equal [ @schedule.id, second_schedule.id ].sort, mixed.unassigned.first.schedule_ids.sort
    assert_equal generated.map(&:id).sort, mixed.unassigned.first.order_ids.sort
  end

  test "materialized and projected occurrences have one identity and distinct states" do
    template = recurring_template
    projected = PlanningOccurrences.new(company: @company, from: @first, to: @second)
    assert_equal :recurring, projected.occurrences.find { |item| item.date == @first }.state
    assert_equal 1, projected.driver_day(driver_id: @driver.id, date: @first).visit_count

    order = DeliveryOrderGenerator.call(company: @company, date: @first).find { |item| item.delivery_schedule_id == @schedule.id }
    assert_equal 4, order.package_count
    unassigned = PlanningOccurrences.new(company: @company, from: @first, to: @second)
    assert_equal 1, unassigned.occurrences.count { |item| item.date == @first && item.schedule_ids.include?(@schedule.id) }
    assert_equal :unassigned, unassigned.occurrences.find { |item| item.date == @first }.state

    run = @company.delivery_runs.create!(name: "Vuelta", scheduled_date: @first, driver: @driver,
      vehicle: @vehicle, weekly_route_template: template, planning_departure: "08:00", status: :draft)
    DeliveryRunPlanner.call(company: @company, delivery_run: run, order_ids: [ order.id ])
    draft = PlanningOccurrences.new(company: @company, from: @first, to: @second)
    assert_equal :draft, draft.occurrences.find { |item| item.date == @first }.state
    assert_equal 1, draft.occurrences.count { |item| item.date == @first }
    assert_equal 4, draft.driver_day(driver_id: @driver.id, date: @first).routes.first.package_count
    assert_equal 1, draft.driver_day(driver_id: @driver.id, date: @first).run_count
    assert_equal [ @vehicle.id ], draft.driver_day(driver_id: @driver.id, date: @first).vehicle_ids

    run.update!(status: :assigned)
    published = PlanningOccurrences.new(company: @company, from: @first, to: @second)
    assert_equal :published, published.occurrences.find { |item| item.date == @first }.state
    assert_equal :recurring, published.occurrences.find { |item| item.date == @second }.state
  end

  test "omissions and a one-time reassignment do not duplicate a recurring occurrence" do
    template = recurring_template
    @company.delivery_schedule_exceptions.create!(delivery_schedule: @schedule, scheduled_date: @second, reason: "omitted")
    other = @company.users.create!(name: "Segundo conductor", role: :driver,
      email_address: "segundo-ruta@example.test", password: "Repartos-test-2026")
    order = DeliveryOrderGenerator.call(company: @company, date: @first).find { |item| item.delivery_schedule_id == @schedule.id }
    run = @company.delivery_runs.create!(name: "Cambio puntual", scheduled_date: @first,
      driver: other, status: :draft, planning_departure: "09:00")
    DeliveryRunPlanner.call(company: @company, delivery_run: run, order_ids: [ order.id ])
    view = PlanningOccurrences.new(company: @company, from: @first, to: @second)
    assert_equal 1, view.occurrences.count { |item| item.schedule_ids.include?(@schedule.id) }
    assert_equal other.id, view.occurrences.find { |item| item.schedule_ids.include?(@schedule.id) }.driver_id
    assert_equal @driver.id, template.driver_id
  end

  test "future template version changes only subsequent recurrence" do
    first_version = recurring_template
    first_version.update!(effective_until: @first)
    other = @company.users.create!(name: "Nuevo conductor", role: :driver,
      email_address: "nuevo-ruta@example.test", password: "Repartos-test-2026")
    next_version = recurring_template(driver: other, effective_from: @second, series_key: first_version.series_key)
    view = PlanningOccurrences.new(company: @company, from: @first, to: @second)
    assert_equal @driver.id, view.occurrences.find { |item| item.date == @first }.driver_id
    assert_equal other.id, view.occurrences.find { |item| item.date == @second }.driver_id
    assert_equal next_version.id, @company.weekly_route_templates.find(next_version.id).id
  end

  test "physical package capacity and real availability are reported without unit conversion" do
    recurring_template
    @vehicle.update!(package_capacity: 3, capacity_quantity: 500, capacity_unit: "kg")
    @company.driver_work_periods.create!(driver: @driver, weekday: 2, starts_at_minute: 10 * 60, ends_at_minute: 18 * 60)
    @company.vehicle_unavailabilities.create!(vehicle: @vehicle, on_date: @first)
    view = PlanningOccurrences.new(company: @company, from: @first, to: @first)
    day = view.driver_day(driver_id: @driver.id, date: @first)
    assert_equal (10 * 60...18 * 60), day.work_period
    assert_equal 4, day.routes.first.package_count
    assert_equal(-1, day.routes.first.available_packages)
    assert_includes day.conflicts, :capacity_exceeded
    assert_includes day.conflicts, :outside_work_hours
    assert_includes day.conflicts, :vehicle_unavailable
  end

  test "a configured driver is unavailable on a day without a shift" do
    recurring_template
    DriverSettings.save!(company: @company, driver: @driver, attributes: {},
      work_days: { "1" => { enabled: true, start: "08:00", end: "17:00" } })
    view = PlanningOccurrences.new(company: @company, from: @first, to: @first)
    day = view.driver_day(driver_id: @driver.id, date: @first)
    assert_nil day.work_period
    assert_includes day.conflicts, :driver_off_shift

    order = DeliveryOrderGenerator.call(company: @company, date: @first).find { |item| item.delivery_schedule_id == @schedule.id }
    error = assert_raises(ArgumentError) do
      PlanningRules.assert_route!(company: @company, date: @first, driver: @driver,
        vehicle: @vehicle, departure: "08:00", orders: [ order ])
    end
    assert_match(/driver_off_shift/, error.message)

    DriverSettings.save!(company: @company, driver: @driver, attributes: {}, work_days: {})
    assert_empty @driver.driver_work_periods.reload
    assert_includes PlanningOccurrences.new(company: @company, from: @second, to: @second)
      .driver_day(driver_id: @driver.id, date: @second).conflicts, :driver_off_shift
  end

  test "preparation uses the same physical capacity and availability checks" do
    order = DeliveryOrderGenerator.call(company: @company, date: @first).find { |item| item.delivery_schedule_id == @schedule.id }
    assert_equal 1, order.load_units
    @vehicle.update!(package_capacity: 3)
    error = assert_raises(ArgumentError) do
      PlanningRules.assert_route!(company: @company, date: @first, driver: @driver,
        vehicle: @vehicle, departure: "08:00", orders: [ order ])
    end
    assert_match(/capacity_exceeded/, error.message)
    @vehicle.update!(package_capacity: 5)
    @company.vehicle_unavailabilities.create!(vehicle: @vehicle, on_date: @first)
    error = assert_raises(ArgumentError) do
      PlanningRules.assert_route!(company: @company, date: @first, driver: @driver,
        vehicle: @vehicle, departure: "08:00", orders: [ order ])
    end
    assert_match(/vehicle_unavailable/, error.message)
  end

  test "simultaneous driver and vehicle reservations are visible in the date range" do
    recurring_template
    second_schedule = @company.delivery_schedules.create!(customer: customers(:one), weekday: 2,
      starts_on: @first, operation_kind: "visita_semanal")
    second_route = @company.weekly_route_templates.create!(series_key: SecureRandom.uuid, weekday: 2,
      effective_from: @first, driver: @driver, vehicle: @vehicle, name: "Segunda vuelta",
      planning_departure: "08:00", routing_origin: "open")
    second_route.weekly_route_members.create!(company: @company, delivery_schedule: second_schedule, position: 1)
    view = PlanningOccurrences.new(company: @company, from: @first, to: @first)
    day = view.driver_day(driver_id: @driver.id, date: @first)
    assert_equal 2, day.run_count
    assert_equal 2, day.visit_count
    assert_includes day.conflicts, :driver_departure_overlap
    assert_includes day.conflicts, :vehicle_departure_overlap
  end

  test "current road duration exposes overlapping turns and work-hour conflicts without guessing unknown duration" do
    order = DeliveryOrderGenerator.call(company: @company, date: @first).find { |item| item.delivery_schedule_id == @schedule.id }
    first_run = @company.delivery_runs.create!(name: "Primera", scheduled_date: @first, driver: @driver,
      vehicle: @vehicle, planning_departure: "08:00", status: :draft)
    DeliveryRunPlanner.call(company: @company, delivery_run: first_run, order_ids: [ order.id ])
    first_run.reload
    second_run = @company.delivery_runs.create!(name: "Segunda", scheduled_date: @first, driver: @driver,
      vehicle: @vehicle, planning_departure: "09:00", status: :draft)
    second_customer = @company.customers.create!(name: "Segunda parada", address: "Otra 123", city: "Adrogué")
    second_order = @company.delivery_orders.create!(customer: second_customer, scheduled_date: @first,
      operation_kind: "visit", load_units: 0, package_count: 0)
    DeliveryRunPlanner.call(company: @company, delivery_run: second_run, order_ids: [ second_order.id ])
    calculation = @company.manual_route_calculations.create!(delivery_run: first_run, state: "ready",
      fingerprint: RouteGeometryFingerprint.for(first_run), dataset_identity: RouteOptimization::Dataset.identity,
      result: { "departure" => 8 * 3600, "finish" => 10 * 3600 })
    @company.driver_work_periods.create!(driver: @driver, weekday: 2, starts_at_minute: 8 * 60, ends_at_minute: 9 * 60)

    day = PlanningOccurrences.new(company: @company, from: @first, to: @first).driver_day(driver_id: @driver.id, date: @first)
    assert_equal 2, day.run_count
    assert_includes day.conflicts, :driver_departure_overlap
    assert_includes day.conflicts, :vehicle_departure_overlap
    assert_includes day.conflicts, :outside_work_hours
    assert_raises(ArgumentError) do
      PlanningRules.assert_route!(company: @company, date: @first, driver: @driver,
        vehicle: @vehicle, departure: "09:30", orders: [], excluding_run: second_run)
    end

    calculation.update!(fingerprint: "stale")
    after = PlanningOccurrences.new(company: @company, from: @first, to: @first).driver_day(driver_id: @driver.id, date: @first)
    assert_not_includes after.conflicts, :driver_departure_overlap
    assert_not_includes after.conflicts, :vehicle_departure_overlap
    @company.update!(work_schedule_enabled: false)
    PlanningRules.assert_route!(company: @company, date: @first, driver: @driver,
      vehicle: @vehicle, departure: "09:30", orders: [], excluding_run: second_run)
  end

  test "known service and reload time prove conflicts without a road estimate" do
    @company.update!(reload_minutes: 0)
    order = DeliveryOrderGenerator.call(company: @company, date: @first).find { |item| item.delivery_schedule_id == @schedule.id }
    first_run = @company.delivery_runs.create!(name: "Primera", scheduled_date: @first, driver: @driver,
      vehicle: @vehicle, planning_departure: "08:00", status: :draft)
    DeliveryRunPlanner.call(company: @company, delivery_run: first_run, order_ids: [ order.id ])
    second_run = @company.delivery_runs.create!(name: "Segunda", scheduled_date: @first, driver: @driver,
      vehicle: @vehicle, planning_departure: "08:12", status: :draft)
    second_customer = @company.customers.create!(name: "Segunda parada", address: "Otra 123", city: "Adrogué")
    second_order = @company.delivery_orders.create!(customer: second_customer, scheduled_date: @first,
      operation_kind: "visit", load_units: 0, package_count: 0)
    DeliveryRunPlanner.call(company: @company, delivery_run: second_run, order_ids: [ second_order.id ])
    @company.update!(reload_minutes: 15)

    routes = PlanningOccurrences.new(company: @company, from: @first, to: @first).driver_day(driver_id: @driver.id, date: @first).routes
    first = routes.find { |route| route.key == "run:#{first_run.id}" }
    assert_nil first.finish_seconds
    assert_equal 8 * 3600 + order.service_minutes * 60, first.minimum_finish_seconds
    assert_includes first.conflicts, :driver_departure_overlap
    assert_includes first.conflicts, :vehicle_departure_overlap

    assert_raises(ArgumentError) do
      PlanningRules.assert_route!(company: @company, date: @first, driver: @driver,
        vehicle: @vehicle, departure: "08:12", orders: [], excluding_run: second_run)
    end
    order.update!(service_minutes: 20)
    assert_raises(ArgumentError) do
      PlanningRules.assert_route!(company: @company, date: @first, driver: @driver,
        vehicle: @vehicle, departure: "08:00", orders: [ order ], excluding_run: first_run)
    end
  end

  test "an empty draft does not reserve a driver or vehicle" do
    order = DeliveryOrderGenerator.call(company: @company, date: @first).find { |item| item.delivery_schedule_id == @schedule.id }
    first_run = @company.delivery_runs.create!(name: "Con paradas", scheduled_date: @first, driver: @driver,
      vehicle: @vehicle, planning_departure: "08:00", status: :draft)
    DeliveryRunPlanner.call(company: @company, delivery_run: first_run, order_ids: [ order.id ])
    empty_run = @company.delivery_runs.create!(name: "Sin paradas", scheduled_date: @first, driver: @driver,
      vehicle: @vehicle, planning_departure: "08:00", status: :draft)

    day = PlanningOccurrences.new(company: @company, from: @first, to: @first).driver_day(driver_id: @driver.id, date: @first)
    assert_equal 1, day.visit_count
    assert_equal 2, day.run_count
    assert day.routes.none? { |route| route.conflicts.include?(:driver_departure_overlap) }
    assert day.routes.none? { |route| route.conflicts.include?(:vehicle_departure_overlap) }
    PlanningRules.assert_existing_run!(run: first_run, orders: [ order ])
    assert_equal 0, empty_run.visits.count
  end

  test "a vehicle in the workshop remains identified and blocks a recurrent route" do
    recurring_template
    @vehicle.update!(status: :shop)
    view = PlanningOccurrences.new(company: @company, from: @first, to: @first)
    route = view.driver_day(driver_id: @driver.id, date: @first).routes.first
    assert_equal @vehicle.id, route.vehicle_id
    assert_includes route.conflicts, :vehicle_unavailable
  end

  test "company controls govern capacity and work-hour conflicts without hiding the values" do
    recurring_template
    @vehicle.update!(package_capacity: 3)
    @company.driver_work_periods.create!(driver: @driver, weekday: 2, starts_at_minute: 600, ends_at_minute: 1080)
    @company.update!(capacity_control_enabled: false, work_schedule_enabled: false)
    route = PlanningOccurrences.new(company: @company, from: @first, to: @first)
      .driver_day(driver_id: @driver.id, date: @first).routes.first
    assert_equal(-1, route.available_packages)
    assert_not_includes route.conflicts, :capacity_exceeded
    assert_not_includes route.conflicts, :outside_work_hours
  end

  test "instant boundaries use the company's timezone and tenant data stays isolated" do
    from = Time.utc(2026, 12, 16, 1)
    to = Time.utc(2026, 12, 16, 2)
    view = PlanningOccurrences.new(company: @company, from: from, to: to)
    assert_equal @first, view.from
    assert_equal @first, view.to
    assert_equal @first, PlanningOccurrences.new(company: @company,
      from: DateTime.iso8601("2026-12-16T01:00:00Z"), to: DateTime.iso8601("2026-12-16T02:00:00Z")).from
    assert view.occurrences.all? { |item| item.customer_id != customers(:other_company).id }
  end

  test "two historical visits for one weekly obligation project once without deleting history" do
    2.times do |index|
      run = @company.delivery_runs.create!(name: "Legado #{index}", scheduled_date: @first, status: :draft)
      run.visits.create!(company: @company, customer: customers(:one), delivery_schedule: @schedule,
        position: 1)
    end
    view = PlanningOccurrences.new(company: @company, from: @first, to: @first)
    assert_equal 2, @company.visits.joins(:delivery_run).where(delivery_runs: { scheduled_date: @first }).count
    assert_equal 1, view.occurrences.count { |item| item.schedule_ids.include?(@schedule.id) }
  end

  private

  def recurring_template(driver: @driver, effective_from: @first, series_key: SecureRandom.uuid)
    template = @company.weekly_route_templates.create!(series_key: series_key, weekday: 2,
      effective_from: effective_from, driver: driver, vehicle: @vehicle, name: "Ruta semanal",
      planning_departure: "08:00", routing_origin: "open")
    template.weekly_route_members.create!(company: @company, delivery_schedule: @schedule, position: 1)
    template
  end
end
