require "application_system_test_case"

class SuperAdminWaterImportLocationsTest < ApplicationSystemTestCase
  test "revisa y confirma una propuesta de ubicación" do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Banfield")
    company = Company.create!(name: "Agua", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 1000, water_price_12l: 800)
    operator = User.create!(name: "Operador", email_address: "browser-geo@test.local", role: "super_admin", password: "password123")
    audit = WaterWorkbookV2Import.create!(company: company, actor: operator, import_key: SecureRandom.uuid, content_digest: "content", review_digest: "review", reference_date: Date.current, confirmed_at: Time.current)
    customer = company.customers.create!(name: "Casa", street: "Mitre", street_number: "123", locality: locality)
    audit.water_import_locations.create!(company: company, customer: customer, address_snapshot: WaterImportLocation.address_for(customer), status: "exact", found_address: "Mitre 123, Banfield", latitude: -34.7, longitude: -58.4)
    visit login_path
    fill_in "email_address", with: operator.email_address
    fill_in "password", with: "password123"
    click_button "Ingresar"
    assert_current_path super_admin_companies_path
    visit super_admin_company_water_import_location_path(company, audit)
    assert_text "Mitre 123, Banfield"
    find("input[name='location_ids[]']", visible: :all).check
    accept_confirm { click_button "Confirmar ubicaciones seleccionadas" }
    assert_text "Ubicaciones confirmadas"
    assert customer.reload.location_manually_confirmed?
  end
end
