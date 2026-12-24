require "application_system_test_case"

class SuperAdminWaterWorkbookV2Test < ApplicationSystemTestCase
  test "super admin revisa y confirma distribuidora de 300 clientes" do
    Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Banfield")
    company = Company.create!(name: "Distribuidora prueba", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 2000, water_price_12l: 1500)
    operator = User.create!(name: "Operador", email_address: "super-browser-#{SecureRandom.hex(4)}@test.local", role: "super_admin", password: "password123")
    3.times do |index|
      company.users.create!(name: "Repartidor #{index + 1}", email_address: "browser-driver-#{index}-#{SecureRandom.hex(4)}@test.local", role: "driver", password: "password123")
    end
    visit login_path
    fill_in "email_address", with: operator.email_address
    fill_in "password", with: "password123"
    click_button "Ingresar"
    assert_current_path super_admin_companies_path
    visit new_super_admin_company_water_workbook_v2_import_path(company)
    assert_text "Descargar plantilla XLSX V2"
    attach_file "Archivo XLSX", Rails.root.join("test/fixtures/files/agua_v2_300.xlsx")
    click_button "Validar archivo"
    assert_text "Clientes nuevos", wait: 60
    assert_text "300"
    assert_text "Confirmar importación"
    save_screenshot(Rails.root.join("tmp/screenshots/super_admin_water_v2_review.png"))
    click_button "Confirmar importación"
    assert_text "Importación completada", wait: 90
    assert_text "Clientes creados: 300"
    assert_equal 300, company.customers.count
    assert_equal operator.id, WaterWorkbookV2Import.find_by!(company: company).actor_id
    assert_empty company.delivery_routes
    assert_empty company.stops
    click_link "Volver al historial"
    assert_text "Historial de importaciones confirmadas"
  end
end
