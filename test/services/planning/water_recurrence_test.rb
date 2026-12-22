require "test_helper"

class Planning::WaterRecurrenceTest < ActiveSupport::TestCase
  test "automatic draft updates estimated quantity and manual edit stays intact" do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Recurrencia Agua")
    company = Company.create!(name: "Recurrencia Agua", province_name: "Buenos Aires",
      business_type: "water_delivery", water_price_20l: 5000, water_price_12l: 3000)
    customer = company.customers.create!(name: "Cliente", street: "Mitre", locality: locality, water_usual_20l: 2)
    schedule = customer.customer_schedules.create!(company: company, weekday: Date.current.cwday,
      starts_on: Date.current, interval_weeks: 1, active: true)

    assert_equal 1, Planning::MaterializeDayStops.new(company: company, scheduled_date: Date.current).call
    stop = company.stops.find_by!(customer_schedule: schedule)
    assert_equal "automatic", stop.water_plan_source
    assert_equal 10_000, stop.amount_to_collect

    customer.update!(water_usual_20l: 1)
    Planning::SyncCustomerFutureStops.new(customer: customer, previous_usual_driver_id: nil).call
    assert_equal 1, stop.reload.water_planned_20l
    assert_equal 5000, stop.amount_to_collect
    assert_equal "automatic", stop.water_plan_source

    stop.update!(water_planned_20l: 3)
    assert_equal "manual", stop.reload.water_plan_source
    customer.update!(water_usual_20l: 0)
    Planning::SyncCustomerFutureStops.new(customer: customer, previous_usual_driver_id: nil).call
    assert_equal 3, stop.reload.water_planned_20l

    schedule.update!(active: false)
    Planning::SyncCustomerFutureStops.new(customer: customer, previous_usual_driver_id: nil).call
    assert company.stops.exists?(id: stop.id)
  end
end
