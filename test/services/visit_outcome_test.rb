require "test_helper"

class VisitOutcomeTest < ActiveSupport::TestCase
  test "a completed weekly visit without merchandise is successful, not an order delivery" do
    company = companies(:one)
    run = company.delivery_runs.create!(name: "Visita semanal", scheduled_date: company.local_date, driver: users(:driver), status: :assigned)
    visit = run.visits.create!(company: company, customer: customers(:one), position: 1)
    assert_nil VisitOutcome.call(visit)
    visit.update!(status: :completed, confirmed_by: users(:driver), recorded_at: Time.current, receipt_version: 1)
    assert_equal "no_merchandise", VisitOutcome.call(visit.reload)
    assert_equal "no_merchandise", DriverRouteMapData.new(run: run, visits: [ visit ]).stops.sole[:outcome]
    assert_equal 1, OperationsSnapshot.new(company: company).visit_counts(run)[:no_merchandise]
  end

  test "completed visit with partial and full orders is partial while failed visit is an attempt" do
    company = companies(:one)
    orders = 2.times.map do
      company.delivery_orders.create!(customer: customers(:one), scheduled_date: company.local_date,
        delivery_order_items_attributes: [ { description: "Pan", quantity: 10, unit: "pack" } ])
    end
    run = company.delivery_runs.new(name: "Dos pedidos", scheduled_date: company.local_date, driver: users(:driver), status: :assigned)
    DeliveryRunPlanner.call(company: company, delivery_run: run, order_ids: orders.map(&:id))
    visit = run.visits.sole
    DriverVisitRecorder.call(user: users(:driver), visit_id: visit.id,
      attributes: { status: "completed", items: visit.delivery_items.map.with_index { |item, index| { id: item.id, delivered_quantity: index.zero? ? "10" : "4" } } })
    assert_equal "partial", VisitOutcome.call(visit.reload)
    assert_equal 1, orders.count { |order| order.reload.fully_delivered? }
    assert_equal 1, orders.count { |order| order.fulfillment_result == "partial" }
  end
end
