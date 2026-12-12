require "test_helper"

class PlatformCrmTest < ActionDispatch::IntegrationTest
  setup do
    @admin = PlatformAdmin.create!(name: "Propietario CRM", email_address: "crm-platform@test.invalid", password: "Platform-test-2026")
  end

  test "company session and expired platform session cannot access CRM" do
    sign_in_as users(:one)
    get platform_prospects_path
    assert_redirected_to new_platform_session_path
    prospect = PlatformProspect.create!(name: "Acceso restringido", company: companies(:one))
    get export_allowed_platform_prospects_path(channel: "email")
    assert_redirected_to new_platform_session_path
    post confirm_sale_platform_prospect_path(prospect), params: { contracted_monthly_price: 100, contracted_currency: "USD", contracted_on: Date.current.iso8601 }
    assert_redirected_to new_platform_session_path
    assert_not prospect.reload.confirmed_sale?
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
    batch = PlatformProspectImport.last
    assert_operator batch.rows.count, :>, 0
    patch platform_prospect_import_path(batch), params: { mapping: { name: "1", locality: "3", province: "5" } }
    assert_response :see_other
    count = batch.reload.summary.fetch("new")
    assert_operator count, :>, 0
    assert_difference "PlatformProspect.count", count do
      post confirm_platform_prospect_import_path(batch)
    end
  end

  test "a synthetic 1021 row CSV can be reviewed and confirmed" do
    login
    csv = CSV.generate do |output|
      output << [ "Empresa", "Localidad", "Web" ]
      1_021.times { |index| output << [ "Prospecto ficticio #{index + 1}", "Quilmes", "https://ficticio-#{index + 1}.example" ] }
    end
    file = Rack::Test::UploadedFile.new(StringIO.new(csv), "text/csv", original_filename: "1021-ficticios.csv")
    read_seconds = elapsed { post platform_prospect_imports_path, params: { file: file } }
    batch = PlatformProspectImport.last
    assert_equal 1_021, batch.rows.count
    review_seconds = elapsed { patch platform_prospect_import_path(batch), params: { mapping: batch.mapping } }
    assert_equal 1_021, batch.reload.summary.fetch("new")
    confirm_seconds = elapsed do
      assert_difference "PlatformProspect.count", 1_021 do
        post confirm_platform_prospect_import_path(batch)
      end
    end
    assert_equal "completed", batch.reload.state
    warn format("CRM import 1021 synthetic rows: upload %.2fs, review %.2fs, confirm %.2fs", read_seconds, review_seconds, confirm_seconds)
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
    assert_no_difference [ "Company.count", "User.count", "PlatformProspectActivity.count" ] do
      post platform_companies_path, params: { prospect_id: prospect.id, confirm_conversion: "1", registration: registration }
    end
  end

  test "contracted MRR uses confirmed amount rather than proposal" do
    login
    prospect = PlatformProspect.create!(name: "Venta ficticia", proposed_monthly_price: 300, currency: "USD")
    patch link_company_platform_prospect_path(prospect), params: { company_id: companies(:one).id,
      confirmed_sale: "1", contracted_monthly_price: "120", contracted_currency: "USD", contracted_on: Date.current.iso8601 }
    assert_equal 120, prospect.reload.contracted_monthly_price
    get platform_dashboard_path
    assert_response :success
    assert_match(/MRR confirmado y activo: USD 120/, response.body)
  end

  test "pilot, sale, later response, cancellation and reactivation preserve company and MRR" do
    login
    post platform_prospects_path, params: { platform_prospect: { name: "Distribuidora piloto", email: "piloto@example.test" } }
    prospect = PlatformProspect.find_by!(name: "Distribuidora piloto")
    post platform_prospect_activities_path(prospect), params: { activity: { kind: "call", description: "Diagnóstico" } }
    patch platform_prospect_path(prospect), params: { platform_prospect: { status: "demo_scheduled", demo_on: Date.current } }
    post platform_prospect_activities_path(prospect), params: { activity: { kind: "demo", description: "Demostración realizada" } }
    post platform_prospect_activities_path(prospect), params: { activity: { kind: "pilot", description: "Piloto iniciado" } }
    patch link_company_platform_prospect_path(prospect), params: { company_id: companies(:one).id }
    assert_equal "En piloto", prospect.reload.commercial_label
    get platform_dashboard_path
    assert_match(/MRR confirmado y activo: USD 0/, response.body)
    patch platform_prospect_path(prospect), params: { platform_prospect: { status: "proposal", proposed_monthly_price: 200, currency: "USD" } }
    assert_difference "prospect.activities.where(kind: 'sale_confirmed').count", 1 do
      post confirm_sale_platform_prospect_path(prospect), params: { contracted_monthly_price: "180", contracted_currency: "USD", contracted_on: Date.current.iso8601 }
    end
    assert_no_difference "prospect.activities.count" do
      post confirm_sale_platform_prospect_path(prospect), params: { contracted_monthly_price: "180", contracted_currency: "USD", contracted_on: Date.current.iso8601 }
    end
    assert_no_difference "prospect.activities.count" do
      post confirm_sale_platform_prospect_path(prospect), params: { contracted_monthly_price: "190", contracted_currency: "USD", contracted_on: Date.current.iso8601 }
    end
    assert_match(/ya está confirmada/, flash[:alert])
    assert_equal 180, prospect.reload.contracted_monthly_price
    assert_equal "won", prospect.reload.status
    get platform_dashboard_path
    assert_match(/MRR confirmado y activo: USD 180/, response.body)
    post correct_price_platform_prospect_path(prospect), params: { contracted_monthly_price: "175", contracted_currency: "USD", notes: "Ajuste acordado" }
    assert_equal 175, prospect.reload.contracted_monthly_price
    assert_includes prospect.activities.where(kind: "price_correction").last.description, "180"
    assert_no_difference "prospect.activities.where(kind: 'price_correction').count" do
      post correct_price_platform_prospect_path(prospect), params: { contracted_monthly_price: "175", contracted_currency: "USD" }
    end
    get platform_dashboard_path
    assert_match(/MRR confirmado y activo: USD 175/, response.body)
    post platform_prospect_activities_path(prospect), params: { activity: { kind: "email_received", description: "Respondió después" } }
    assert_equal "won", prospect.reload.status
    post platform_prospect_activities_path(prospect), params: { activity: { kind: "demo", description: "Nueva demostración" } }
    post platform_prospect_activities_path(prospect), params: { activity: { kind: "pilot", description: "Segundo piloto" } }
    assert_equal "won", prospect.reload.status
    get platform_dashboard_path
    assert_match(/MRR confirmado y activo: USD 175/, response.body)
    post cancel_sale_platform_prospect_path(prospect), params: { cancelled_on: Date.current.iso8601, confirm_cancel: "1", cancellation_reason: "Fin del piloto" }
    assert_equal "Cliente cancelado", prospect.reload.commercial_label
    assert_no_difference "prospect.activities.where(kind: 'sale_cancelled').count" do
      post cancel_sale_platform_prospect_path(prospect), params: { cancelled_on: Date.current.iso8601, confirm_cancel: "1" }
    end
    get platform_dashboard_path
    assert_match(/MRR confirmado y activo: USD 0/, response.body)
    assert_equal companies(:one), prospect.company
    assert companies(:one).users.exists?
    assert_equal 175, prospect.contracted_monthly_price
    assert prospect.activities.where(kind: "sale_cancelled").exists?
    post reactivate_sale_platform_prospect_path(prospect)
    assert_equal "Cliente pago activo", prospect.reload.commercial_label
    assert_equal 1, prospect.activities.where(kind: "sale_cancelled").count
    assert_equal 1, prospect.activities.where(kind: "sale_reactivated").count
    post reactivate_sale_platform_prospect_path(prospect)
    assert_equal 1, prospect.activities.where(kind: "sale_reactivated").count
    get platform_dashboard_path
    assert_match(/MRR confirmado y activo: USD 175/, response.body)
  end

  test "invalid prospect registration leaves no company, user or conversion activity" do
    login
    prospect = PlatformProspect.create!(name: "Alta atómica")
    registration = { name: "Empresa nueva", province: "Buenos Aires", time_zone: "America/Argentina/Buenos_Aires",
      administrator_name: "Admin", administrator_email: users(:one).email_address, password: "Company-test-2026" }
    [ {}, { administrator_email: "other@example.test", password: "short" },
      { administrator_email: "other@example.test", province: "Provincia inválida" },
      { administrator_email: "other@example.test", time_zone: "No/Zone" } ].each do |changes|
      assert_no_difference [ "Company.count", "User.count", "PlatformProspectActivity.count" ] do
        post platform_companies_path, params: { prospect_id: prospect.id, confirm_conversion: "1", registration: registration.merge(changes) }
      end
      assert_nil prospect.reload.company_id
    end
  end

  test "agenda exposes every row after the first hundred" do
    login
    105.times { |index| PlatformProspect.create!(name: "Agenda sintética #{index}", next_action_at: 1.day.ago) }
    get platform_agenda_path
    assert_response :success
    assert_select "h2", text: /Seguimientos vencidos \(105\)/
    assert_select "a", text: "Ver todos"
    get platform_agenda_path(section: "overdue", page: 4)
    assert_response :success
    assert_select "a", text: "Agenda sintética 104"
  end

  test "allowed export uses central contact rules and general export includes restrictions" do
    login
    allowed = PlatformProspect.create!(name: "Habilitada", email: "ok@example.test", contact_permission: "requested",
      permission_source: "Formulario", permission_on: Date.current)
    PlatformProspect.create!(name: "Sin permiso", email: "no@example.test")
    PlatformProspect.create!(name: "Baja", email: "baja@example.test", contact_permission: "authorized",
      permission_source: "Formulario", permission_on: Date.current, unsubscribed_on: Date.current)
    get export_allowed_platform_prospects_path(channel: "email")
    assert_includes response.body, "Habilitada"
    assert_not_includes response.body, "Sin permiso"
    assert_not_includes response.body, "Baja"
    get export_platform_prospects_path
    assert_includes response.body, "Fecha_baja"
    assert_includes response.body, allowed.id.to_s
  end

  test "manual duplicate CUIT shows the existing prospect" do
    login
    existing = PlatformProspect.create!(name: "CUIT existente", cuit: "20-12345678-9")
    assert_no_difference "PlatformProspect.count" do
      post platform_prospects_path, params: { platform_prospect: { name: "Duplicada", cuit: "20 12345678 9" } }
    end
    assert_response :unprocessable_entity
    assert_select "a[href=?]", platform_prospect_path(existing), text: "Ver prospecto con ese CUIT"
    other = PlatformProspect.create!(name: "Otra empresa")
    patch platform_prospect_path(other), params: { platform_prospect: { cuit: "20-12345678-9" } }
    assert_response :unprocessable_entity
    assert_nil other.reload.cuit
  end

  test "historical activity and unsubscribe do not downgrade a proposal or a sale" do
    login
    prospect = PlatformProspect.create!(name: "Historial", company: companies(:one))
    prospect.actor = @admin
    prospect.update!(status: "proposal")
    post platform_prospect_activities_path(prospect), params: { activity: { kind: "note", description: "Nota actual" } }
    post platform_prospect_activities_path(prospect), params: { activity: { kind: "email_received", description: "Respuesta anterior", occurred_at: 1.day.ago } }
    assert_equal "proposal", prospect.reload.status
    post confirm_sale_platform_prospect_path(prospect), params: { contracted_monthly_price: "190", contracted_currency: "USD", contracted_on: Date.current.iso8601 }
    post platform_prospect_activities_path(prospect), params: { activity: { kind: "unsubscribe", description: "No más mensajes" } }
    assert_equal "won", prospect.reload.status
    patch platform_prospect_path(prospect), params: { platform_prospect: { archived: true } }
    get platform_dashboard_path
    assert_match(/MRR confirmado y activo: USD 190/, response.body)
  end

  test "closed opportunity reopens only through the explicit action" do
    login
    prospect = PlatformProspect.create!(name: "Oportunidad cerrada")
    patch platform_prospect_path(prospect), params: { platform_prospect: { status: "won" } }
    assert_response :unprocessable_entity
    assert_not prospect.reload.confirmed_sale?
    patch platform_prospect_path(prospect), params: { platform_prospect: { status: "lost" } }
    assert_equal "lost", prospect.reload.status
    patch platform_prospect_path(prospect), params: { platform_prospect: { status: "interested" } }
    assert_response :unprocessable_entity
    assert_equal "lost", prospect.reload.status
    post reopen_platform_prospect_path(prospect)
    assert_response :see_other
    assert_equal "researching", prospect.reload.status
    assert_equal 2, prospect.activities.where(kind: "status_change").count
  end

  test "conversion activity failure rolls back company registration" do
    login
    prospect = PlatformProspect.create!(name: "Conversión con falla")
    registration = { name: "Empresa temporal", province: "Buenos Aires", time_zone: "America/Argentina/Buenos_Aires",
      administrator_name: "Admin", administrator_email: "atomic@example.test", password: "Company-test-2026" }
    PlatformProspectActivity.prepend(Module.new do
      def save!(**options)
        raise ActiveRecord::RecordInvalid, self if kind == "conversion" && Thread.current[:fail_commercial_conversion]
        super
      end
    end)
    Thread.current[:fail_commercial_conversion] = true
    assert_no_difference [ "Company.count", "User.count", "PlatformProspectActivity.count" ] do
      post platform_companies_path, params: { prospect_id: prospect.id, confirm_conversion: "1", registration: registration }
    end
    assert_nil prospect.reload.company_id
  ensure
    Thread.current[:fail_commercial_conversion] = false
  end

  test "commercial linking validation failure rolls back company and principal" do
    login
    prospect = PlatformProspect.create!(name: "Vínculo inválido")
    prospect.update_columns(status: "invalid")
    registration = { name: "Empresa temporal", province: "Buenos Aires", time_zone: "America/Argentina/Buenos_Aires",
      administrator_name: "Admin", administrator_email: "invalid-link@example.test", password: "Company-test-2026" }
    assert_no_difference [ "Company.count", "User.count", "PlatformProspectActivity.count" ] do
      post platform_companies_path, params: { prospect_id: prospect.id, confirm_conversion: "1", registration: registration }
    end
    assert_nil prospect.reload.company_id
  end

  test "import review flags shared contact and domain within one file without merging" do
    login
    csv = "Empresa,Localidad,Email,Web\nEmpresa A,Lanús,shared@example.test,https://shared.example\nEmpresa B,Quilmes,shared@example.test,https://shared.example\n"
    file = Rack::Test::UploadedFile.new(StringIO.new(csv), "text/csv", original_filename: "coincidencias.csv")
    post platform_prospect_imports_path, params: { file: file }
    batch = PlatformProspectImport.last
    patch platform_prospect_import_path(batch), params: { mapping: batch.mapping }
    assert_equal 2, batch.reload.summary.fetch("ambiguous")
    assert_no_difference "PlatformProspect.count" do
      post confirm_platform_prospect_import_path(batch)
    end
  end

  test "import does not merge same name and locality with conflicting CUIT" do
    login
    PlatformProspect.create!(name: "Misma empresa", locality: "Lanús", cuit: "20-12345678-9")
    csv = "Empresa,Localidad,CUIT\nMisma empresa,Lanús,27-12345678-9\n"
    file = Rack::Test::UploadedFile.new(StringIO.new(csv), "text/csv", original_filename: "cuit-distinto.csv")
    post platform_prospect_imports_path, params: { file: file }
    batch = PlatformProspectImport.last
    patch platform_prospect_import_path(batch), params: { mapping: batch.mapping }
    assert_equal 1, batch.reload.summary.fetch("ambiguous")
  end

  private

  def elapsed
    start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    yield
    Process.clock_gettime(Process::CLOCK_MONOTONIC) - start
  end

  def login
    post platform_session_path, params: { email_address: @admin.email_address, password: "Platform-test-2026" }
  end
end
