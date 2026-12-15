require "test_helper"
require_relative "../test_helpers/workflow_test_helper"

class RepartidorV4Test < ActionDispatch::IntegrationTest
  include WorkflowTestHelper
  test "driver receives the three v4 tabs and tenant causes" do
    order = workflow_order(rows: [ { description: "Agua", unit: "box", quantity: 5 } ])
    workflow_plan([ order ])
    sign_in_as users(:driver)
    get repartidor_root_path
    assert_response :success
    assert_select ".bottom-nav .nav-item", 3
    assert_select "#screen-v4-route"
    assert_select ".v4-report-form select[name=cause_id] option", minimum: 18
    assert_select ".v4-route-dialog .v4-report-form"
    assert_equal 0, companies(:two).incident_causes.count
  end
end
