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
    assert_not prospect.update(status: "interested")
    prospect.commercial_change = :reopen
    prospect.update!(status: "interested")
    assert_equal 3, prospect.activities.where(kind: "status_change").count
  end

  test "CUIT is optional, normalized and unique on create and update" do
    first = PlatformProspect.create!(name: "Primera", cuit: "20-12345678-9")
    assert_equal "20123456789", first.cuit
    assert PlatformProspect.new(name: "Sin CUIT", cuit: " ").valid?
    assert_not PlatformProspect.new(name: "Inválido", cuit: "12-3").valid?
    assert_not PlatformProspect.new(name: "Con letra", cuit: "20x123456789").valid?
    second = PlatformProspect.new(name: "Segunda", cuit: "20 12345678 9")
    assert_not second.valid?
    assert_includes second.errors[:cuit].join, "otro prospecto"
    other = PlatformProspect.create!(name: "Otra")
    assert_not other.update(cuit: first.cuit)
    assert first.update(cuit: "20-12345678-9")
  end

  test "activity transition advances only open current opportunities" do
    prospect = PlatformProspect.create!(name: "Ejemplo")
    assert_equal "replied", prospect.status_after_activity("email_received", Time.current)
    prospect.actor = @admin
    prospect.update!(status: "proposal")
    assert_nil prospect.status_after_activity("email_received", Time.current)
    prospect.update!(status: "lost")
    assert_nil prospect.status_after_activity("pilot", Time.current)
  end

  test "future cancellation remains active until its effective date" do
    prospect = PlatformProspect.create!(name: "Contrato futuro", company: companies(:one))
    commercial = PlatformProspectCommercial.new(prospect, admin: @admin)
    commercial.confirm!(price: 150, currency: "ARS", date: Date.current.iso8601)
    commercial.cancel!(date: 2.days.from_now.to_date.iso8601)
    assert prospect.reload.active_contract?(Date.current)
    assert PlatformProspect.active_contracts(Date.current).where(id: prospect.id).exists?
    assert_not prospect.active_contract?(2.days.from_now.to_date)
    assert_not PlatformProspect.active_contracts(2.days.from_now.to_date).where(id: prospect.id).exists?
  end

  test "a zero price cannot confirm a paid customer" do
    prospect = PlatformProspect.create!(name: "Prueba gratuita", company: companies(:one))
    assert_raises(ActiveRecord::RecordInvalid) do
      PlatformProspectCommercial.new(prospect, admin: @admin).confirm!(price: 0, currency: "USD", date: Date.current.iso8601)
    end
    assert_not prospect.reload.confirmed_sale?
    assert_equal 0, prospect.activities.where(kind: "sale_confirmed").count
  end

  test "MRR scope excludes every incomplete legacy contract field independently" do
    good_company = Company.create!(name: "Contrato completo", province: "Buenos Aires", time_zone: "America/Argentina/Buenos_Aires")
    good = PlatformProspect.create!(name: "Completo", company: good_company)
    PlatformProspectCommercial.new(good, admin: @admin).confirm!(price: 180, currency: "USD", date: Date.current.iso8601)
    [ [ :company_id, nil ], [ :contracted_monthly_price, nil ], [ :contracted_monthly_price, 0 ], [ :contracted_on, nil ],
      [ :contracted_currency, nil ], [ :contracted_currency, "EUR" ] ].each_with_index do |(field, value), index|
      company = Company.create!(name: "Legado #{index}", province: "Buenos Aires", time_zone: "America/Argentina/Buenos_Aires")
      prospect = PlatformProspect.create!(name: "Incompleto #{index}")
      prospect.update_columns(company_id: company.id, status: "won", confirmed_sale: true,
        contracted_monthly_price: 200, contracted_currency: "USD", contracted_on: Date.current)
      prospect.update_columns(field => value)
    end
    assert_equal [ good.id ], PlatformProspect.active_contracts.pluck(:id)
    assert_equal({ "USD" => 180 }, PlatformProspect.active_contracts.group(:contracted_currency).sum(:contracted_monthly_price))
  end

  test "contact links require permission and respect channel and unsubscribe" do
    prospect = PlatformProspect.create!(name: "Empresa de ejemplo", email: "publico@example.test", whatsapp: "5491112345678")
    assert_not prospect.contact_allowed?(:email)
    prospect.update!(contact_permission: "requested", permission_source: "Formulario propio", permission_on: Date.current,
      communication_preferences: "whatsapp")
    assert prospect.contact_allowed?(:whatsapp)
    assert_not prospect.contact_allowed?(:email)
    prospect.update!(archived: true)
    assert_not prospect.contact_allowed?(:whatsapp)
    prospect.update!(archived: false)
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
