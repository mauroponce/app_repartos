require "test_helper"

class PlatformCrmTest < ActionDispatch::IntegrationTest
  setup do
    @admin = PlatformAdmin.create!(name: "Propietario CRM", email_address: "crm-platform@test.invalid", password: "Platform-test-2026")
  end

  test "company session and expired platform session cannot access CRM" do
    sign_in_as users(:one)
    get platform_prospects_path
    assert_redirected_to new_platform_session_path
    login
    get platform_prospects_path
    assert_response :success
    @admin.platform_sessions.update_all(expires_at: 1.minute.ago)
    get platform_prospects_path
    assert_redirected_to new_platform_session_path
  end

  test "create, filter, activity, follow up, and dashboard" do
    login
    assert_difference "PlatformProspect.count", 1 do
      post platform_prospects_path, params: { platform_prospect: { name: "Distribuidora sintética", fleet_type: "own", vehicle_count: 5, status: "qualified" } }
    end
    prospect = PlatformProspect.last
    get new_platform_prospect_path
    assert_response :success
    get platform_prospect_path(prospect)
    assert_response :success
    assert_select "a[href^='mailto:']", count: 0
    get edit_platform_prospect_path(prospect)
    assert_response :success
    get platform_prospects_path(q: "sintética", status: "qualified")
    assert_response :success
    assert_select "a", text: prospect.name
    patch platform_prospect_path(prospect), params: { platform_prospect: { status: "contacted" } }
    assert_equal 1, prospect.activities.where(kind: "status_change").count
    patch platform_prospect_path(prospect), params: { platform_prospect: { status: "demo_scheduled", demo_on: Date.current } }
    assert_equal "demo_scheduled", prospect.reload.status
    post platform_prospect_activities_path(prospect), params: { activity: { kind: "call", description: "Hablamos", result: "Quiere demo" } }
    assert prospect.reload.last_contact_at
    patch follow_up_platform_prospect_path(prospect), params: { operation: "tomorrow", next_action: "Llamar" }
    assert prospect.reload.next_action_at
    assert_difference "prospect.activities.where(kind: 'follow_up').count", 1 do
      patch follow_up_platform_prospect_path(prospect), params: { operation: "complete", result: "Realizado" }
    end
    patch follow_up_platform_prospect_path(prospect), params: { operation: "complete" }
    assert_equal 1, prospect.activities.where(kind: "follow_up").count
    get platform_agenda_path
    assert_response :success
    get platform_dashboard_path
    assert_response :success
    patch platform_prospect_path(prospect), params: { platform_prospect: { do_not_contact: true } }
    assert prospect.reload.do_not_contact?
    assert_equal 1, prospect.activities.where(kind: "unsubscribe").count
  end

  test "CSV requires review, skips matches, preserves unsubscribe, and is idempotent" do
    login
    existing = PlatformProspect.create!(name: "Empresa previa", locality: "Lanús", do_not_contact: true)
    csv = "Empresa,Web,Rubro,Fecha de contacto,Localidad,Evidencia pública,Flota declarada\nEmpresa previa,,Alimentos,,Lanús,Directorio,5 camionetas\nEmpresa nueva,https://nueva.example,Distribución,,Quilmes,Fuente pública,3 camiones\n"
    file = Rack::Test::UploadedFile.new(StringIO.new(csv), "text/csv", original_filename: "prospectos.csv")
    post platform_prospect_imports_path, params: { file: file }
    batch = PlatformProspectImport.last
    assert_equal "mapping", batch.state
    patch platform_prospect_import_path(batch), params: { mapping: batch.mapping }
    assert_equal({ "existing" => 1, "new" => 1 }, batch.reload.summary, "#{batch.mapping.inspect} rows=#{batch.rows.count} alert=#{flash[:alert]}")
    get platform_prospect_import_path(batch, state: "existing")
    assert_response :success
    assert_difference "PlatformProspect.count", 1 do
      post confirm_platform_prospect_import_path(batch)
    end
    assert_equal "completed", batch.reload.state
    assert existing.reload.do_not_contact?
    assert_no_difference "PlatformProspect.count" do
      post confirm_platform_prospect_import_path(batch)
    end
    file = Rack::Test::UploadedFile.new(StringIO.new(csv), "text/csv", original_filename: "prospectos.csv")
    assert_no_difference "PlatformProspectImport.count" do
      post platform_prospect_imports_path, params: { file: file }
    end
    get export_platform_prospects_path(q: "nueva")
    assert_response :success
    assert_includes response.body, "Empresa nueva"
  end

  test "export neutralizes spreadsheet formulas" do
    login
    PlatformProspect.create!(name: "=1+1")
    get export_platform_prospects_path
    assert_response :success
    assert_includes response.body, "'=1+1"
  end

  test "XLSX can be staged without creating prospects" do
    login
    path = Rails.root.join("docs/ejemplos/clientes/clientes_importacion_simple.xlsx")
    file = Rack::Test::UploadedFile.new(path, "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet")
    assert_no_difference "PlatformProspect.count" do
      post platform_prospect_imports_path, params: { file: file }
    end
    assert_response :see_other
    assert_operator PlatformProspectImport.last.rows.count, :>, 0
  end

  test "a synthetic 1021 row CSV can be reviewed and confirmed" do
    login
    csv = CSV.generate do |output|
      output << [ "Empresa", "Localidad", "Web" ]
      1_021.times { |index| output << [ "Prospecto ficticio #{index + 1}", "Quilmes", "https://ficticio-#{index + 1}.example" ] }
    end
    file = Rack::Test::UploadedFile.new(StringIO.new(csv), "text/csv", original_filename: "1021-ficticios.csv")
    post platform_prospect_imports_path, params: { file: file }
    batch = PlatformProspectImport.last
    assert_equal 1_021, batch.rows.count
    patch platform_prospect_import_path(batch), params: { mapping: batch.mapping }
    assert_equal 1_021, batch.reload.summary.fetch("new")
    assert_difference "PlatformProspect.count", 1_021 do
      post confirm_platform_prospect_import_path(batch)
    end
    assert_equal "completed", batch.reload.state
  end

  test "conversion requires explicit confirmation and keeps commercial history" do
    login
    prospect = PlatformProspect.create!(name: "Empresa futura")
    get new_platform_company_path(prospect_id: prospect.id)
    assert_response :success
    registration = { name: "Empresa futura", province: "Buenos Aires", time_zone: "America/Argentina/Buenos_Aires",
      administrator_name: "Administradora", administrator_email: "admin@futura.test", password: "Company-test-2026" }
    assert_no_difference "Company.count" do
      post platform_companies_path, params: { prospect_id: prospect.id, registration: registration }
    end
    assert_difference [ "Company.count", "User.count" ], 1 do
      post platform_companies_path, params: { prospect_id: prospect.id, confirm_conversion: "1", registration: registration }
    end
    assert prospect.reload.company
    assert_equal "conversion", prospect.activities.last.kind
    assert_not prospect.confirmed_sale?
    assert_no_difference "Company.count" do
      post platform_companies_path, params: { prospect_id: prospect.id, confirm_conversion: "1", registration: registration }
    end
  end

  test "contracted MRR uses confirmed amount rather than proposal" do
    login
    prospect = PlatformProspect.create!(name: "Venta ficticia", proposed_monthly_price: 300, currency: "USD")
    patch link_company_platform_prospect_path(prospect), params: { company_id: companies(:one).id,
      confirmed_sale: "1", contracted_monthly_price: "120", contracted_currency: "USD" }
    assert_equal 120, prospect.reload.contracted_monthly_price
    get platform_dashboard_path
    assert_response :success
    assert_match(/USD:.*120/, response.body)
  end

  private

  def login
    post platform_session_path, params: { email_address: @admin.email_address, password: "Platform-test-2026" }
  end
end
