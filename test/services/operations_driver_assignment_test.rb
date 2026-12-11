require "test_helper"

class OperationsDriverAssignmentTest < ActiveSupport::TestCase
  test "changes only the route driver, audits the decision, and rejects stale or foreign requests" do
    company = companies(:one)
    new_driver = company.users.create!(name: "Refuerzo", email_address: "refuerzo@example.test", role: :driver, password: "Repartos-test-2026")
    order = company.delivery_orders.create!(customer: customers(:one), scheduled_date: company.local_date,
      delivery_order_items_attributes: [ { description: "Pan", unit: "pack", quantity: 1 } ])
    run = company.delivery_runs.new(name: "Cambio seguro", scheduled_date: company.local_date, driver: users(:driver), status: :assigned)
    DeliveryRunPlanner.call(company: company, delivery_run: run, order_ids: [ order.id ])
    original_visit = order.reload.visit_id
    version = run.assignment_version
    OperationsDriverAssignment.call(user: users(:supervisor), run_id: run.id, driver_id: new_driver.id, assignment_version: version, reason: "Avería")
    assert_equal new_driver.id, run.reload.driver_id
    assert_equal original_visit, order.reload.visit_id
    assert_operator run.assignment_version, :>, version
    audit = company.delivery_run_driver_changes.last
    assert_equal users(:driver).id, audit.from_driver_id
    assert_equal new_driver.id, audit.to_driver_id
    assert_equal "Avería", audit.reason
    assert_raises(ArgumentError) { OperationsDriverAssignment.call(user: users(:one), run_id: run.id, driver_id: users(:driver).id, assignment_version: version, reason: "Viejo") }
    assert_raises(ActiveRecord::RecordNotFound) { OperationsDriverAssignment.call(user: users(:one), run_id: run.id, driver_id: users(:other_driver).id, assignment_version: run.assignment_version, reason: "Ajeno") }
    assert_raises(ArgumentError) { OperationsDriverAssignment.call(user: users(:driver), run_id: run.id, driver_id: users(:driver).id, assignment_version: run.assignment_version, reason: "Sin permiso") }
  end
end
