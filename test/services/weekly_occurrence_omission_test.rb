require "test_helper"

class WeeklyOccurrenceOmissionTest < ActiveSupport::TestCase
  test "omitting and recovering one weekly obligation preserves a punctual order at the same stop" do
    company = companies(:one)
    date = company.local_date
    schedule = company.delivery_schedules.create!(customer: customers(:one), weekday: date.cwday,
      starts_on: date, operation_kind: "visita_semanal")
    weekly = DeliveryOrderGenerator.call(company: company, date: date).find { |order| order.delivery_schedule_id == schedule.id }
    extra = company.delivery_orders.create!(customer: weekly.customer, scheduled_date: date, operation_kind: "delivery",
      delivery_order_items_attributes: [ { description: "Caja extra", unit: "box", quantity: 1 } ])
    run = company.delivery_runs.create!(name: "Prueba", generation_key: SecureRandom.uuid, scheduled_date: date, status: :draft)
    DeliveryRunPlanner.call(company: company, delivery_run: run, order_ids: [ weekly.id, extra.id ])

    WeeklyOccurrenceOmission.omit!(company: company, order_id: weekly.id, date: date,
      expected_order_revision: weekly.reload.updated_at.iso8601(6), expected_visit_id: weekly.visit_id,
      expected_run_id: run.id, expected_run_revision: run.reload.updated_at.iso8601(6),
      expected_review_key: RoutePublication.review_key(run))
    assert weekly.reload.cancelled?
    assert_nil weekly.visit_id
    assert_equal run.id, extra.reload.visit.delivery_run_id
    assert company.delivery_schedule_exceptions.exists?(delivery_schedule: schedule, scheduled_date: date)
    DeliveryOrderGenerator.call(company: company, date: date)
    assert_equal 1, company.delivery_orders.where(delivery_schedule: schedule, scheduled_date: date).count

    WeeklyOccurrenceOmission.recover!(company: company, schedule_id: schedule.id, date: date)
    assert weekly.reload.pending?
    assert_nil weekly.visit_id
    assert_not company.delivery_schedule_exceptions.exists?(delivery_schedule: schedule, scheduled_date: date)
    assert_equal run.id, extra.reload.visit.delivery_run_id
  end

  test "stale assigned or newly assigned obligations cannot be omitted" do
    company = companies(:one)
    date = company.local_date + 1
    schedule = company.delivery_schedules.create!(customer: customers(:one), weekday: date.cwday,
      starts_on: date, operation_kind: "visita_semanal")
    order = DeliveryOrderGenerator.call(company: company, date: date).find { |row| row.delivery_schedule_id == schedule.id }
    free_revision = order.updated_at.iso8601(6)
    first = company.delivery_runs.create!(name: "Camila", scheduled_date: date, status: :draft)
    DeliveryRunPlanner.call(company: company, delivery_run: first, order_ids: [ order.id ])
    assert_raises(ArgumentError) do
      WeeklyOccurrenceOmission.omit!(company: company, order_id: order.id, date: date,
        expected_order_revision: free_revision, expected_visit_id: nil, expected_run_id: nil, expected_run_revision: nil,
        expected_review_key: nil)
    end
    assert order.reload.pending?
    assert_not company.delivery_schedule_exceptions.exists?(delivery_schedule: schedule, scheduled_date: date)

    seen = { expected_order_revision: order.updated_at.iso8601(6), expected_visit_id: order.visit_id,
      expected_run_id: first.id, expected_run_revision: first.reload.updated_at.iso8601(6),
      expected_review_key: RoutePublication.review_key(first) }
    DeliveryRunPlanner.remove(company: company, delivery_run: first, order_id: order.id)
    second = company.delivery_runs.create!(name: "Lucas", scheduled_date: date, status: :draft)
    DeliveryRunPlanner.call(company: company, delivery_run: second, order_ids: [ order.id ])
    error = assert_raises(ArgumentError) { WeeklyOccurrenceOmission.omit!(company: company, order_id: order.id, date: date, **seen) }
    assert_match(/Esta parada cambió/, error.message)
    assert_equal second.id, order.reload.visit.delivery_run_id
    assert_not company.delivery_schedule_exceptions.exists?(delivery_schedule: schedule, scheduled_date: date)
  end

  test "publishing a viewed draft rejects omission without changing follow up" do
    company = companies(:one)
    date = company.local_date + 1
    schedule = company.delivery_schedules.create!(customer: customers(:one), weekday: date.cwday,
      starts_on: date, operation_kind: "visita_semanal")
    order = DeliveryOrderGenerator.call(company: company, date: date).find { |row| row.delivery_schedule_id == schedule.id }
    run = company.delivery_runs.create!(name: "Camila", scheduled_date: date, status: :draft)
    DeliveryRunPlanner.call(company: company, delivery_run: run, order_ids: [ order.id ])
    seen = { expected_order_revision: order.reload.updated_at.iso8601(6), expected_visit_id: order.visit_id,
      expected_run_id: run.id, expected_run_revision: run.reload.updated_at.iso8601(6),
      expected_review_key: RoutePublication.review_key(run) }
    run.update!(driver: users(:driver), status: :assigned)
    assert_raises(ArgumentError) { WeeklyOccurrenceOmission.omit!(company: company, order_id: order.id, date: date, **seen) }
    assert order.reload.pending?
    assert_equal run.id, order.visit.delivery_run_id
    assert_not company.delivery_schedule_exceptions.exists?(delivery_schedule: schedule, scheduled_date: date)
  end

  test "omitting the last draft stop closes the empty run and recovery offers one order" do
    company = companies(:one)
    date = company.local_date + 1
    schedule = company.delivery_schedules.create!(customer: customers(:one), weekday: date.cwday,
      starts_on: date, operation_kind: "visita_semanal")
    order = DeliveryOrderGenerator.call(company: company, date: date).find { |row| row.delivery_schedule_id == schedule.id }
    run = company.delivery_runs.create!(name: "Única parada", scheduled_date: date, status: :draft)
    DeliveryRunPlanner.call(company: company, delivery_run: run, order_ids: [ order.id ])
    result = WeeklyOccurrenceOmission.omit!(company: company, order_id: order.id, date: date,
      expected_order_revision: order.reload.updated_at.iso8601(6), expected_visit_id: order.visit_id,
      expected_run_id: run.id, expected_run_revision: run.reload.updated_at.iso8601(6),
      expected_review_key: RoutePublication.review_key(run))
    assert result[:empty]
    assert run.reload.cancelled?
    assert_empty run.visits.reload
    WeeklyOccurrenceOmission.recover!(company: company, schedule_id: schedule.id, date: date)
    2.times { DeliveryOrderGenerator.call(company: company, date: date) }
    assert_equal 1, company.delivery_orders.where(delivery_schedule: schedule, scheduled_date: date).count
    assert order.reload.pending?
    assert_nil order.visit_id
  end

  test "a publication request blocks omission even before the run timestamp changes" do
    company = companies(:one)
    date = company.local_date + 1
    schedule = company.delivery_schedules.create!(customer: customers(:one), weekday: date.cwday,
      starts_on: date, operation_kind: "visita_semanal")
    order = DeliveryOrderGenerator.call(company: company, date: date).find { |row| row.delivery_schedule_id == schedule.id }
    run = company.delivery_runs.create!(name: "Pendiente de publicar", scheduled_date: date, status: :draft, driver: users(:driver))
    DeliveryRunPlanner.call(company: company, delivery_run: run, order_ids: [ order.id ])
    seen = { expected_order_revision: order.reload.updated_at.iso8601(6), expected_visit_id: order.visit_id,
      expected_run_id: run.id, expected_run_revision: run.reload.updated_at.iso8601(6),
      expected_review_key: RoutePublication.review_key(run) }
    company.route_publications.create!(delivery_run: run, requested_by: users(:one), state: "pending", input_key: "test")
    assert_equal seen[:expected_run_revision], run.reload.updated_at.iso8601(6)
    assert_raises(ArgumentError) { WeeklyOccurrenceOmission.omit!(company: company, order_id: order.id, date: date, **seen) }
    assert order.reload.pending?
    assert_not company.delivery_schedule_exceptions.exists?(delivery_schedule: schedule, scheduled_date: date)
  end
end
