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

    WeeklyOccurrenceOmission.omit!(company: company, order_id: weekly.id, date: date)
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
end
