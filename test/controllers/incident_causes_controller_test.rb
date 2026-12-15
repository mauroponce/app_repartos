require "test_helper"

class IncidentCausesControllerTest < ActionDispatch::IntegrationTest
  test "defaults are scoped and a renamed cause keeps the original incident text" do
    sign_in_as users(:one)
    get incident_causes_path
    assert_response :success
    assert_equal 17, companies(:one).incident_causes.count
    assert_equal 0, companies(:two).incident_causes.count

    cause = companies(:one).incident_causes.find_by!(name: "Producto dañado")
    incident = companies(:one).incidents.create!(source_key: "cause-test", kind: "damaged", description: "Envase abierto",
      incident_cause: cause, cause_name: cause.name, reporter: users(:one))
    patch incident_cause_path(cause), as: :json, params: { incident_cause: { name: "Envase abierto", group: "goods", priority: "urgent",
      comment_required: true, active: true, lock_version: cause.lock_version } }
    assert_response :success
    assert_equal "Producto dañado", incident.reload.display_cause
    assert_equal "Envase abierto", cause.reload.name

    post incident_causes_path, as: :json, params: { incident_cause: { name: "  ENVÁSE   Abierto  ", group: "goods", priority: "normal", active: true } }
    assert_response :unprocessable_entity
  end

  test "reorder is tenant scoped and enforces version" do
    sign_in_as users(:one)
    get incident_causes_path
    first = companies(:one).incident_causes.find_by!(name: "Local cerrado")
    second = companies(:one).incident_causes.find_by!(name: "Cliente ausente")
    post move_incident_cause_path(second), as: :json, params: { direction: "up", version: second.lock_version }
    assert_response :success
    assert_equal 1, second.reload.position
    assert_equal 2, first.reload.position
    post move_incident_cause_path(second), as: :json, params: { direction: "down", version: 0 }
    assert_response :conflict

    sign_in_as users(:two)
    patch incident_cause_path(first), as: :json, params: { incident_cause: { name: "Otro", group: "visit", priority: "normal", lock_version: first.lock_version } }
    assert_response :not_found
  end
end
