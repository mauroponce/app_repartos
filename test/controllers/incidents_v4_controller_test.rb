require "test_helper"
require_relative "../test_helpers/workflow_test_helper"

class IncidentsV4ControllerTest < ActionDispatch::IntegrationTest
  include WorkflowTestHelper
  test "inbox renders with company incidents and preserves tenant isolation" do
    sign_in_as users(:one)
    incident = companies(:one).incidents.create!(source_key: "v4-inbox-test", kind: "other", cause_name: "Envase abierto",
      description: "Dos cajas dañadas", reporter: users(:one), priority: "urgent")
    other = companies(:two).incidents.create!(source_key: "v4-other-test", kind: "other", description: "Otro cliente", reporter: users(:two))
    get incidents_path
    assert_response :success, flash[:alert]
    assert_select ".ixReport", text: /Envase abierto/
    assert_no_match(/Otro cliente/, response.body)
    get incident_path(incident, panel: 1)
    assert_response :success
    assert_match(/Tomar caso/, response.body)
    get incident_path(other, panel: 1)
    assert_response :not_found
  end

  test "take and resolve require a fresh version and preserve the original outcome" do
    sign_in_as users(:one)
    incident = companies(:one).incidents.create!(source_key: "v4-decision-test", kind: "other", outcome: "failed",
      description: "Local cerrado", reporter: users(:one))
    post act_incident_path(incident), as: :json, params: { operation_id: SecureRandom.uuid,
      decision: { action: "take", version: incident.lock_version, message: "" } }
    assert_response :success
    assert_equal users(:one), incident.reload.assigned_to
    assert_equal "follow_up", incident.status
    post act_incident_path(incident), as: :json, params: { operation_id: SecureRandom.uuid,
      decision: { action: "resolve", version: incident.lock_version, message: "Cliente avisado" } }
    assert_response :success
    assert_equal "resolved", incident.reload.status
    assert_equal "failed", incident.outcome
    assert_equal 2, incident.workflow_events.where(action: %w[take resolve]).count
  end

  test "administration can report on its published route with explicit authorship" do
    order = workflow_order
    run = workflow_plan([ order ])
    sign_in_as users(:one)
    get new_incident_path
    assert_response :success, flash[:alert]
    cause = companies(:one).incident_causes.find_by!(name: "Local cerrado")
    operation_id = SecureRandom.uuid
    payload = { operation_id: operation_id, report: { delivery_run_id: run.id, visit_id: order.reload.visit_id,
      cause_id: cause.id, description: "El local avisó por teléfono" } }
    assert_difference "Incident.count", 1 do
      post incidents_path, as: :json, params: payload
      assert_response :created
    end
    incident = companies(:one).incidents.find(JSON.parse(response.body).fetch("incident_id"))
    assert_equal users(:one), incident.reporter
    assert_equal "pending_notice", incident.outcome
    assert order.visit.reload.pending?
    post incidents_path, as: :json, params: payload
    assert_response :created
    assert_equal 1, companies(:one).incidents.where(source_key: "manual:#{operation_id}").count
  end

  test "manual report opens on a selected stop and records a verified partial result" do
    order = workflow_order(rows: [ { description: "Agua", unit: "box", quantity: 5 }, { description: "Gaseosa", unit: "box", quantity: 3 } ])
    order.update!(package_count: 8)
    run = workflow_plan([ order ])
    visit = order.reload.visit
    sign_in_as users(:one)
    get new_incident_path(date: run.scheduled_date, delivery_run_id: run.id, visit_id: visit.id)
    assert_response :success
    assert_select "select[name='report[visit_id]'] option[value='#{visit.id}'][selected]"
    cause = companies(:one).incident_causes.find_by!(name: "Producto dañado")
    rows = visit.delivery_items.order(:id).map { |item| { id: item.id, delivered_quantity: item.description == "Agua" ? 2 : 3 } }
    post incidents_path, as: :json, params: { operation_id: SecureRandom.uuid,
      report: { delivery_run_id: run.id, visit_id: visit.id, cause_id: cause.id,
        outcome: "partial", description: "Confirmado por teléfono", items_json: rows.to_json } }
    assert_response :created
    incident = companies(:one).incidents.find(JSON.parse(response.body).fetch("incident_id"))
    assert_equal "partial", incident.outcome
    assert_equal 3, incident.pending_packages
    assert_equal [ 2, 3 ], visit.delivery_items.order(:id).pluck(:delivered_quantity).map(&:to_i)
  end
end
