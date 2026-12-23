require "application_system_test_case"

class CustomerProductsSystemTest < ApplicationSystemTestCase
  test "alta y edición de consumo habitual y precios especiales" do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Preferencias sistema")
    company = Company.create!(name: "Agua", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 1000, water_price_12l: 800)
    admin = company.users.create!(name: "Admin", email_address: "customer-products-system@test.com", password: "password123", role: "admin")
    soda = company.products.create!(name: "Soda", price: 500)
    visit login_path
    fill_in "email_address", with: admin.email_address
    fill_in "password", with: "password123"
    click_button "Ingresar"
    assert_current_path admin_planning_path
    visit new_admin_customer_path
    fill_in "Calle", with: "Mitre"
    fill_in "Nombre del cliente (opcional)", with: "Ana"
    find("#customer_locality_id", visible: :all).sibling(".rh-cselect-trigger").click
    find(".rh-cselect-option", text: locality.name).click
    click_button "+ Agregar producto"
    within('[data-customer-products-target="usualRows"]') do
      select "Bidón de agua de 20 L", from: "Producto"
      fill_in "Cantidad habitual", with: "2"
    end
    find("summary", text: "Precios especiales").click
    click_button "+ Agregar precio especial"
    within('[data-customer-products-target="priceRows"]') do
      select "Soda", from: "Producto"
      fill_in "Precio especial (ARS)", with: "0"
    end
    click_button "Guardar cliente"
    assert_current_path admin_customers_path
    customer = company.customers.find_by!(name: "Ana")
    assert_equal 2, customer.water_usual_20l
    assert_equal 0, customer.customer_products.find_by!(product: soda).special_price
    visit edit_admin_customer_path(customer)
    within('[data-customer-products-target="usualRows"]') { find("button", text: "Quitar").click }
    within('[data-customer-products-target="priceRows"]') { find("button", text: "Quitar").click }
    click_button "Guardar cambios"
    assert_current_path admin_customers_path
    assert_equal 0, customer.reload.water_usual_20l
    assert_empty customer.customer_products
  end
end
