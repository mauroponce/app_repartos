require "test_helper"
require_relative "../test_helpers/workflow_test_helper"

class WorkflowIntegrityTest < ActiveSupport::TestCase
  include WorkflowTestHelper
  include ActionCable::TestHelper

  test "workflow broadcasts contain only invalidations and never target another company or driver" do
    company, driver = companies(:one), users(:driver)
    own = Turbo::StreamsChannel.verified_stream_name(Turbo::StreamsChannel.signed_stream_name([ company, "user_#{driver.id}", :workflow_driver ]))
    foreign = Turbo::StreamsChannel.verified_stream_name(Turbo::StreamsChannel.signed_stream_name([ companies(:two), "user_#{users(:other_driver).id}", :workflow_driver ]))
    assert_broadcasts(foreign, 0) do
      assert_broadcasts(own, 2) do
        WorkflowActions.new(users(:one)).create_task(operation_id: SecureRandom.uuid, attributes: { title: "Instrucción privada del cliente", description: "Detalle sensible", category: "operational", assignee_id: driver.id })
      end
    end
    assert broadcasts(own).all? { |payload| payload.include?("workflow_refresh") && !payload.include?("sensible") && !payload.include?("cliente") }
  end
end
