require "test_helper"

class WaterImportTemplateTest < ActionDispatch::IntegrationTest
  setup do
    Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Banfield")
  end

  test "administrador de agua descarga la plantilla y el importador aún la rechaza" do
    company = Company.create!(name: "Agua", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 1000, water_price_12l: 800)
    admin = company.users.create!(name: "Admin", email_address: "plantilla@test.local", password: "password123", role: "admin")
    post session_path, params: { email_address: admin.email_address, password: "password123" }
    get template_admin_customer_imports_path
    assert_response :success
    assert_match(/attachment/, response.headers["Content-Disposition"])
    assert_equal "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet", response.media_type
    assert_equal File.binread(Rails.root.join("app/assets/templates/plantilla_importacion_agua.xlsx")), response.body

    file = Rack::Test::UploadedFile.new(Rails.root.join("app/assets/templates/plantilla_importacion_agua.xlsx"),
      "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet", true)
    assert_no_difference "CustomerImport.count" do
      post admin_customer_imports_path, params: { customer_import: { source_file: file } }
    end
    assert_redirected_to new_admin_customer_import_path
    follow_redirect!
    assert_match(/no se pueden importar archivos con hoja Recorridos/i, response.body)
  end

  test "empresa general no accede a la plantilla de agua" do
    company = Company.create!(name: "General", province_name: "Buenos Aires")
    admin = company.users.create!(name: "Admin", email_address: "general@test.local", password: "password123", role: "admin")
    post session_path, params: { email_address: admin.email_address, password: "password123" }
    get template_admin_customer_imports_path
    assert_response :not_found
  end
end
