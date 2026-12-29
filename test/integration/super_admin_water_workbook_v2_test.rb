require "test_helper"
require "cgi"
require "zip"

class SuperAdminWaterWorkbookV2Test < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper
  setup do
    @locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Banfield")
    @company = Company.create!(name: "Agua V2", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 2000, water_price_12l: 1500)
    @super_admin = User.create!(name: "Operador", email_address: "super-#{SecureRandom.hex(5)}@test.local", role: "super_admin", password: "password123")
    @admin = @company.users.create!(name: "Admin", email_address: "admin-#{SecureRandom.hex(5)}@test.local", role: "admin", password: "password123")
    @driver = @company.users.create!(name: "Chofer", email_address: "driver-#{SecureRandom.hex(5)}@test.local", role: "driver", password: "password123")
    sign_in(@super_admin)
  end

  test "descarga plantilla, importa y repite confirmación sin duplicar" do
    get template_super_admin_company_water_workbook_v2_imports_path(@company)
    assert_response :success
    assert_includes response.media_type, "spreadsheetml"
    get instructions_super_admin_company_water_workbook_v2_imports_path(@company)
    assert_response :success
    with_workbook do |file|
      upload(file)
      draft = WaterWorkbookV2Draft.last
      assert_redirected_to super_admin_company_water_workbook_v2_import_path(@company, draft)
      follow_redirect!
      assert_response :success
      get super_admin_company_water_workbook_v2_import_path(@company, draft), params: { page: { invalid: 1 }, section: { invalid: 1 } }
      assert_response :success
      assert_match(/Clientes nuevos/, response.body)
      assert_match(/Confirmar importación/, response.body)
      post confirm_super_admin_company_water_workbook_v2_import_path(@company, draft)
      assert_response :redirect
      audit = WaterWorkbookV2Import.find_by!(company: @company)
      assert_equal @super_admin.id, audit.actor_id
      assert_equal 1, @company.customers.count
      assert_equal 0, @company.stops.count
      post confirm_super_admin_company_water_workbook_v2_import_path(@company, draft)
      assert_equal 1, WaterWorkbookV2Import.where(company: @company).count
      assert_equal 1, @company.customers.count
      follow_redirect!
      assert_match(/Importación completada/, response.body)
      get super_admin_company_water_workbook_v2_imports_path(@company)
      assert_match(/Historial de importaciones confirmadas/, response.body)
      assert_match(/Operador/, response.body)
    end
  end

  test "errores bloquean confirmación y CSV protege fórmulas" do
    with_workbook(code: "=1+1") do |file|
      upload(file)
      draft = WaterWorkbookV2Draft.last
      get super_admin_company_water_workbook_v2_import_path(@company, draft, section: "errors")
      assert_response :success
      assert_match(/Errores bloqueantes/, response.body)
      assert_no_match(/Confirmar importación/, response.body)
      get errors_super_admin_company_water_workbook_v2_import_path(@company, draft, format: :csv)
      assert_response :success
      assert_includes response.body, "'=1+1"
      post confirm_super_admin_company_water_workbook_v2_import_path(@company, draft)
      assert_equal 0, WaterWorkbookV2Import.where(company: @company).count
    end
  end

  test "la revisión desactualizada requiere una nueva revisión explícita" do
    with_workbook do |file|
      upload(file)
      draft = WaterWorkbookV2Draft.last
      get super_admin_company_water_workbook_v2_import_path(@company, draft)
      @company.customers.create!(name: "Anterior", external_code: "001", street: "Mitre", locality: @locality)
      get super_admin_company_water_workbook_v2_import_path(@company, draft)
      assert_match(/información cambió/, response.body)
      post confirm_super_admin_company_water_workbook_v2_import_path(@company, draft)
      assert_empty WaterWorkbookV2Import.where(company: @company)
      post review_super_admin_company_water_workbook_v2_import_path(@company, draft)
      get super_admin_company_water_workbook_v2_import_path(@company, draft)
      assert_match(/Valores anteriores.*Anterior.*Valores nuevos|Valores anteriores.*Valores nuevos.*Anterior/m, response.body)
      assert_match(/Nombre: Cliente/, response.body)
      post confirm_super_admin_company_water_workbook_v2_import_path(@company, draft)
      assert_equal 1, WaterWorkbookV2Import.where(company: @company).count
      assert_equal "Cliente", @company.customers.find_by!(external_code: "001").name
    end
  end

  test "no confirma sin abrir la revisión en la sesión" do
    with_workbook do |file|
      upload(file)
      draft = WaterWorkbookV2Draft.last
      post confirm_super_admin_company_water_workbook_v2_import_path(@company, draft)
      assert_empty WaterWorkbookV2Import.where(company: @company)
      get super_admin_company_water_workbook_v2_import_path(@company, draft)
      post confirm_super_admin_company_water_workbook_v2_import_path(@company, draft)
      assert_equal 1, WaterWorkbookV2Import.where(company: @company).count
    end
  end

  test "volver a ingresar requiere abrir nuevamente la revisión" do
    with_workbook do |file|
      upload(file)
      draft = WaterWorkbookV2Draft.last
      get super_admin_company_water_workbook_v2_import_path(@company, draft)
      sign_in(@super_admin)
      post confirm_super_admin_company_water_workbook_v2_import_path(@company, draft)
      assert_empty WaterWorkbookV2Import.where(company: @company)
      get super_admin_company_water_workbook_v2_import_path(@company, draft)
      post confirm_super_admin_company_water_workbook_v2_import_path(@company, draft)
      assert_equal 1, WaterWorkbookV2Import.where(company: @company).count
    end
  end

  test "archivo alterado y lote de otra empresa no se pueden confirmar" do
    with_workbook do |file|
      upload(file)
      draft = WaterWorkbookV2Draft.last
      other = Company.create!(name: "Otra", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 1000, water_price_12l: 800)
      post confirm_super_admin_company_water_workbook_v2_import_path(other, draft)
      assert_response :not_found
      get super_admin_company_water_workbook_v2_import_path(@company, draft)
      draft.update!(file_digest: "0" * 64)
      post confirm_super_admin_company_water_workbook_v2_import_path(@company, draft)
      assert_empty WaterWorkbookV2Import.where(company: @company)
    end
  end

  test "otro super admin no puede reutilizar un lote ajeno" do
    with_workbook do |file|
      upload(file)
      draft = WaterWorkbookV2Draft.last
      other = User.create!(name: "Otro", email_address: "otro-#{SecureRandom.hex(4)}@test.local", role: "super_admin", password: "password123")
      sign_in(other)
      get super_admin_company_water_workbook_v2_import_path(@company, draft)
      assert_response :not_found
      post confirm_super_admin_company_water_workbook_v2_import_path(@company, draft)
      assert_response :not_found
      assert_empty WaterWorkbookV2Import.where(company: @company)
    end
  end

  test "administradores y repartidores no acceden a ningún paso V2" do
    with_workbook do |file|
      upload(file)
      draft = WaterWorkbookV2Draft.last
      [ @admin, @driver ].each do |user|
        sign_in(user)
        [ super_admin_company_water_workbook_v2_imports_path(@company), new_super_admin_company_water_workbook_v2_import_path(@company),
          template_super_admin_company_water_workbook_v2_imports_path(@company), instructions_super_admin_company_water_workbook_v2_imports_path(@company),
          super_admin_company_water_workbook_v2_import_path(@company, draft), errors_super_admin_company_water_workbook_v2_import_path(@company, draft),
          result_super_admin_company_water_workbook_v2_imports_path(@company, audit_id: 123) ].each do |path|
          get path
          assert_response :redirect
        end
        [ review_super_admin_company_water_workbook_v2_import_path(@company, draft), confirm_super_admin_company_water_workbook_v2_import_path(@company, draft),
          super_admin_company_water_workbook_v2_imports_path(@company) ].each do |path|
          post path
          assert_response :redirect
        end
      end
      assert_empty WaterWorkbookV2Import.where(company: @company)
    end
  end

  test "sólo super admin real accede y agua no inicia importación V1" do
    general = Company.create!(name: "General", province_name: "Buenos Aires")
    get super_admin_company_water_workbook_v2_imports_path(general)
    assert_response :not_found
    post impersonate_super_admin_company_path(@company), params: { reason: "Soporte" }
    get new_super_admin_company_water_workbook_v2_import_path(@company)
    assert_response :redirect
    get new_admin_customer_import_path
    assert_redirected_to admin_customer_imports_path
    post admin_customer_imports_path
    assert_redirected_to admin_customer_imports_path
    delete impersonation_path
    sign_in(@driver)
    get template_super_admin_company_water_workbook_v2_imports_path(@company)
    assert_response :redirect
    sign_in(@admin)
    get super_admin_company_water_workbook_v2_imports_path(@company)
    assert_response :redirect
  end

  test "solo soporte de Super Admin accede a importaciones V1 históricas" do
    legacy = @company.customer_imports.create!(uploaded_by: @admin, status: "completed")
    sign_in(@admin)
    get admin_customers_path
    assert_select "a[href=?]", admin_customer_imports_path, count: 0
    get admin_customer_imports_path
    assert_response :not_found
    get admin_customer_import_path(legacy)
    assert_response :not_found
    sign_in(@super_admin)
    post impersonate_super_admin_company_path(@company), params: { reason: "Revisión de historial", destination: "customer_imports" }
    assert_redirected_to admin_customer_imports_path
    get admin_customer_imports_path
    assert_response :success
    assert_select "a[href=?]", admin_customer_import_path(legacy)
    get admin_customer_import_path(legacy)
    assert_response :success
  end

  test "no acepta extensiones ajenas ni lotes vencidos" do
    Tempfile.create([ "archivo", ".csv" ]) do |file|
      file.write("contenido")
      file.flush
      assert_no_difference "WaterWorkbookV2Draft.count" do
        upload(file.path)
      end
      assert_redirected_to new_super_admin_company_water_workbook_v2_import_path(@company)
    end
    with_workbook do |file|
      upload(file)
      draft = WaterWorkbookV2Draft.last
      draft.update!(expires_at: 1.second.ago)
      get super_admin_company_water_workbook_v2_import_path(@company, draft)
      assert_response :not_found
      post confirm_super_admin_company_water_workbook_v2_import_path(@company, draft)
      assert_response :not_found
    end
  end

  test "el vencimiento elimina el lote temporal sin borrar auditoría" do
    with_workbook do |file|
      upload(file)
      draft = WaterWorkbookV2Draft.last
      get super_admin_company_water_workbook_v2_import_path(@company, draft)
      post confirm_super_admin_company_water_workbook_v2_import_path(@company, draft)
      audit_id = draft.reload.water_workbook_v2_import_id
      blob = draft.source_file.blob
      draft.update!(expires_at: 1.minute.ago)
      perform_enqueued_jobs { PurgeExpiredWaterWorkbookV2DraftsJob.perform_now }
      assert_not WaterWorkbookV2Draft.exists?(draft.id)
      assert WaterWorkbookV2Import.exists?(audit_id)
      assert_not ActiveStorage::Blob.exists?(blob.id)
      assert_not blob.service.exist?(blob.key)
    end
  end

  test "conserva saldos y visitas anteriores y descarta parámetros manipulados" do
    existing = @company.customers.create!(name: "Existente", street: "Otra", locality: @locality)
    existing.water_account_entries.create!(company: @company, actor: @admin, kind: "opening", amount: 500)
    stop = @company.stops.create!(customer: existing, scheduled_date: Date.current - 1, status: "delivered")
    snapshot = stop.attributes
    with_workbook do |file|
      upload(file)
      draft = WaterWorkbookV2Draft.last
      get super_admin_company_water_workbook_v2_import_path(@company, draft)
      post confirm_super_admin_company_water_workbook_v2_import_path(@company, draft), params: { actor_id: @admin.id, company_id: @company.id,
        import_key: "otra", approval_reference: "alterada", status: "completed" }
      assert_equal @super_admin.id, WaterWorkbookV2Import.find_by!(company: @company).actor_id
      assert_equal 500, existing.reload.water_account_balance
      assert_equal snapshot, stop.reload.attributes
    end
  end

  test "importa 300 clientes completos y no duplica al confirmar otra vez" do
    3.times do |index|
      @company.users.create!(name: "Repartidor #{index + 1}", email_address: "v2-#{index}-#{SecureRandom.hex(4)}@test.local", role: "driver", password: "password123")
    end
    upload(Rails.root.join("test/fixtures/files/agua_v2_300.xlsx"))
    draft = WaterWorkbookV2Draft.last
    get super_admin_company_water_workbook_v2_import_path(@company, draft)
    assert_response :success
    get super_admin_company_water_workbook_v2_import_path(@company, draft, section: "products")
    assert_match(/Sifón soda/, response.body)
    assert_match(/Precio:/, response.body)
    get super_admin_company_water_workbook_v2_import_path(@company, draft, section: "routes")
    assert_match(/Repartidor 1/, response.body)
    post confirm_super_admin_company_water_workbook_v2_import_path(@company, draft)
    assert_equal 300, @company.customers.count
    assert_equal 300, @company.customer_schedules.count
    assert_equal @super_admin.id, WaterWorkbookV2Import.find_by!(company: @company).actor_id
    assert_empty @company.stops
    post confirm_super_admin_company_water_workbook_v2_import_path(@company, draft)
    assert_equal 300, @company.customers.count
    assert_equal 1, WaterWorkbookV2Import.where(company: @company).count
  end

  private

  def sign_in(user)
    delete session_path if cookies[:session_id].present?
    post session_path, params: { email_address: user.email_address, password: "password123" }
  end

  def upload(path)
    post super_admin_company_water_workbook_v2_imports_path(@company), params: { source_file: fixture_file_upload(path, "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet") }
  end

  def with_workbook(code: "001")
    Tempfile.create([ "water_v2", ".xlsx" ]) do |file|
      File.binwrite(file.path, Rails.root.join("app/assets/templates/plantilla_importacion_agua_v2.xlsx").binread)
      rows = [ Imports::ParseWaterWorkbookV2::HEADERS.fetch("CLIENTES"), [ code, "Cliente", nil, "Mitre", "123", "Banfield" ] ]
      rows << [ code, "Otro", nil, "Mitre", "124", "Banfield" ] if code == "=1+1"
      body = rows.each_with_index.map do |row, index|
        cells = row.each_with_index.filter_map do |value, column|
          next if value.nil?
          "<c r=\"#{('A'.ord + column).chr}#{index + 1}\" t=\"inlineStr\"><is><t>#{CGI.escapeHTML(value.to_s)}</t></is></c>"
        end.join
        "<row r=\"#{index + 1}\">#{cells}</row>"
      end.join
      xml = %(<?xml version="1.0"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>#{body}</sheetData></worksheet>)
      Zip::File.open(file.path) { |zip| zip.get_output_stream("xl/worksheets/sheet1.xml") { |stream| stream.write(xml) } }
      yield file.path
    end
  end
end
