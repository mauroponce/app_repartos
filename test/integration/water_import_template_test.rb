require "test_helper"

class WaterImportTemplateTest < ActionDispatch::IntegrationTest
  setup do
    Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Banfield")
  end

  test "administrador de agua no inicia nuevas importaciones V1" do
    company = Company.create!(name: "Agua", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 1000, water_price_12l: 800)
    admin = company.users.create!(name: "Admin", email_address: "plantilla@test.local", password: "password123", role: "admin")
    post session_path, params: { email_address: admin.email_address, password: "password123" }
    get template_admin_customer_imports_path
    assert_redirected_to admin_customer_imports_path

    file = Rack::Test::UploadedFile.new(Rails.root.join("app/assets/templates/plantilla_importacion_agua.xlsx"),
      "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet", true)
    assert_no_difference "CustomerImport.count" do
      post admin_customer_imports_path, params: { customer_import: { source_file: file } }
    end
    assert_redirected_to admin_customer_imports_path
    follow_redirect!
    assert_match(/Super Admin/i, response.body)
  end

  test "empresa general no accede a la plantilla de agua" do
    company = Company.create!(name: "General", province_name: "Buenos Aires")
    admin = company.users.create!(name: "Admin", email_address: "general@test.local", password: "password123", role: "admin")
    post session_path, params: { email_address: admin.email_address, password: "password123" }
    get template_admin_customer_imports_path
    assert_response :not_found
  end

  test "importaciones históricas de agua son de solo lectura" do
    company = Company.create!(name: "Agua", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 1000, water_price_12l: 800)
    admin = company.users.create!(name: "Admin", email_address: "historico@test.local", password: "password123", role: "admin")
    import = company.customer_imports.create!(uploaded_by: admin, status: "ready_for_review")
    row = import.rows.create!(company: company, row_number: 2, normalized_name: "Anterior", raw_data: {})
    post session_path, params: { email_address: admin.email_address, password: "password123" }

    get admin_customer_import_path(import)
    assert_response :success
    assert_select "form[action=?]", commit_admin_customer_import_path(import), count: 0
    assert_select "form[action*=?]", "filas/#{row.id}", count: 0

    patch update_row_admin_customer_import_path(import, row_id: row.id), params: { customer_import_row: { normalized_name: "Modificado" } }
    assert_redirected_to admin_customer_imports_path
    assert_equal "Anterior", row.reload.normalized_name
    assert_no_difference "Customer.count" do
      post commit_admin_customer_import_path(import)
    end
    assert_redirected_to admin_customer_imports_path
    assert_equal "ready_for_review", import.reload.status
  end
end
