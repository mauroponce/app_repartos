require "test_helper"

class DemoV2SeedsTest < ActiveSupport::TestCase
  test "approved demonstration is tenant separated, exact and idempotent" do
    prior_companies = Company.count
    company = DemoV2Seeds.install!
    assert_equal prior_companies + 1, Company.count
    assert_equal 17, company.customers.count
    assert_equal 7, company.users.driver.count
    assert_equal 5, company.vehicles.count
    assert_equal [ 80, 60, 140, 200, 75 ], company.vehicles.order(:id).pluck(:package_capacity)
    projection = PlanningOccurrences.new(company: company, from: DemoV2Seeds::DATE, to: DemoV2Seeds::DATE)
    assert_equal 12, projection.occurrences.size
    assert_equal 120, projection.occurrences.sum { |item| item.package_count.to_i }
    assert_equal 12, projection.unassigned.size
    assert_equal 12, projection.occurrences.map(&:key).uniq.size
    tuesday = DemoV2Seeds::DATE + 1.day
    visits = PlanningOccurrences.new(company: company, from: tuesday, to: tuesday).occurrences
    assert_equal 2, visits.size
    assert visits.all? { |item| item.package_count == 0 }
    assert_difference "company.delivery_orders.where(scheduled_date: tuesday).count", 2 do
      DeliveryOrderGenerator.call(company: company, date: tuesday)
    end
    assert company.delivery_orders.where(scheduled_date: tuesday).all?(&:visit_kind?)
    counts = [ Company.count, User.count, Vehicle.count, Customer.count, DeliverySchedule.count, DeliveryScheduleItem.count ]
    assert_equal company, DemoV2Seeds.install!
    assert_equal counts, [ Company.count, User.count, Vehicle.count, Customer.count, DeliverySchedule.count, DeliveryScheduleItem.count ]
    assert_equal 0, companies(:one).customers.where(external_code: "C-101").count
  end
end
