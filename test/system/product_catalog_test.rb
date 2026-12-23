require "application_system_test_case"

class ProductCatalogSystemTest < ApplicationSystemTestCase
  test "admin creates a product and reviews a bulk price increase" do
    Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Catálogo sistema")
    company = Company.create!(name: "Agua sistema", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 1000, water_price_12l: 800)
    admin = company.users.create!(name: "Admin", email_address: "catalog-system@test.com", password: "password123", role: "admin")
    visit login_path
    fill_in "email_address", with: admin.email_address
    fill_in "password", with: "password123"
    click_button "Ingresar"
    assert_current_path admin_planning_path
    visit admin_products_path
    assert_text "Los productos adicionales todavía no están disponibles"
    click_link "Nuevo producto"
    fill_in "Nombre", with: "Soda"
    fill_in "Precio de venta", with: "100"
    find("#product_sale_unit", visible: :all).sibling(".rh-cselect-trigger").click
    find(".rh-cselect-option", text: "Pack").click
    fill_in "O crear un tipo de envase", with: "Sifón"
    click_button "Guardar producto"
    assert_text "Soda"
    assert_text "Sifón"
    click_link "Actualizar precios"
    within("tr", text: "Soda") { find("input[type=checkbox]").check }
    fill_in "Aumento porcentual opcional", with: "10"
    click_button "Revisar cambios"
    assert_text "$110,00"
    click_button "Confirmar cambios"
    assert_text "$110,00"
    assert_equal 110, company.products.find_by!(name: "Soda").price
  end
end
