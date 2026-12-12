require "test_helper"

class PlatformProspectTest < ActiveSupport::TestCase
  setup do
    @admin = PlatformAdmin.create!(name: "Propietario", email_address: "crm-owner@test.invalid", password: "Platform-test-2026")
  end

  test "unknown criteria do not become zero or false and score is explainable" do
    prospect = PlatformProspect.create!(name: "Distribuidora sintética")
    assert_equal 0, prospect.score
    assert_equal 0, prospect.known_criteria
    assert_equal "Información insuficiente", prospect.score_details.grade
    assert_equal 8, prospect.score_details.pending.size
    prospect.update!(fleet_type: "own", vehicle_count: 5, daily_deliveries: 60, recurring_deliveries: true,
      uses_excel: true, uses_whatsapp: true, admin_count: 2, province: "CABA")
    assert_equal 100, prospect.score
    assert_equal 8, prospect.known_criteria
    assert_equal "A", prospect.score_details.grade
  end

  test "status changes are recorded and a note does not count as contact" do
    prospect = PlatformProspect.create!(name: "Empresa de ejemplo")
    assert_not prospect.update(status: "contacted")
    assert_equal "new", prospect.reload.status
    prospect.actor = @admin
    prospect.update!(status: "contacted")
    assert_equal "status_change", prospect.activities.last.kind
    prospect.activities.create!(platform_admin: @admin, kind: "note", description: "Investigación", occurred_at: Time.current)
    assert_nil prospect.reload.last_contact_at
    prospect.activities.create!(platform_admin: @admin, kind: "call", description: "Llamada", occurred_at: Time.current)
    assert prospect.reload.last_contact_at
    prospect.update!(status: "lost")
    prospect.update!(status: "interested")
    assert_equal 3, prospect.activities.where(kind: "status_change").count
  end

  test "contact links require permission and respect channel and unsubscribe" do
    prospect = PlatformProspect.create!(name: "Empresa de ejemplo", email: "publico@example.test", whatsapp: "5491112345678")
    assert_not prospect.contact_allowed?(:email)
    prospect.update!(contact_permission: "requested", permission_source: "Formulario propio", permission_on: Date.current,
      communication_preferences: "whatsapp")
    assert prospect.contact_allowed?(:whatsapp)
    assert_not prospect.contact_allowed?(:email)
    prospect.update!(unsubscribed_on: Date.current)
    assert_not prospect.contact_allowed?(:whatsapp)
  end

  test "directory URLs are not corporate domains" do
    prospect = PlatformProspect.create!(name: "Empresa ficticia", website: "https://directorio.example/listado/empresa")
    assert_nil prospect.corporate_domain
    prospect.update!(website: "https://empresa.example/")
    assert_equal "empresa.example", prospect.reload.corporate_domain
  end
end
