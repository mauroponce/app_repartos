require "test_helper"

class DemoPilotSeedsTest < ActiveSupport::TestCase
  test "isolated pilot scenario has honest map points and preserved delivery history" do
    company = Company.create!(name: "Escenario de prueba", slug: "escenario-demo-piloto-test", province: "Buenos Aires",
      routing_workday_minutes: 480, depot_latitude: -34.797, depot_longitude: -58.34, routing_return_to_depot: true)
    DemoPilotSeeds.new(company).populate

    assert_equal 3, company.users.driver.count
    assert_equal 36, company.customers.count
    assert_equal 56, company.delivery_orders.count
    assert_equal 3, company.delivery_runs.count
    assert_equal 20, company.delivery_orders.where(scheduled_date: company.local_date + 1).count
    assert_equal 8, company.delivery_orders.unplanned.where(scheduled_date: company.local_date).count
    assert_equal 2, company.route_publications.where(state: "manual").count
    assert_equal 1, company.delivery_run_driver_changes.count
    assert_equal 2, company.delivery_orders.needs_attention.count
    assert company.customers.all? { |customer| customer.contact.include?("coordenada sintética") }
    assert_equal 1, company.delivery_runs.where.not(declared_finished_at: nil).count
  end
end
