require "application_system_test_case"

class ProductCatalogSystemTest < ApplicationSystemTestCase
  test "admin manages products, filters and bulk prices in the drawer on desktop and mobile" do
    Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Catálogo sistema")
    Company.create!(name: "Agua sistema", province_name: "Buenos Aires", business_type: "water_delivery",
      water_price_20l: 1000, water_price_12l: 800).then do |company|
      admin = company.users.create!(name: "Admin", email_address: "catalog-system@test.com",
        password: "password123", role: "admin")
      visit login_path
      fill_in "email_address", with: admin.email_address
      fill_in "password", with: "password123"
      click_button "Ingresar"
      assert_current_path admin_planning_path, wait: 20
      visit admin_products_path
      assert_text "Catálogo de productos"
      click_link "Agregar producto", match: :first
      within "dialog[open]" do
        fill_in "Nombre del producto", with: "Soda"
        fill_in "Precio de venta (ARS)", with: "100"
        click_button "Guardar producto"
      end
      assert_no_selector "dialog[open]"
      assert_text "Soda"
      product = company.products.find_by!(name: "Soda")
      within "tr", text: "Soda" do
        click_link "Editar"
      end
      within "dialog[open]" do
        fill_in "Precio de venta (ARS)", with: "120"
        uncheck "Producto activo"
        click_button "Guardar cambios"
      end
      assert_no_selector "dialog[open]"
      assert_not product.reload.active?
      within "tr", text: "Soda" do
        assert_text "Inactivo"
      end
      find("input[aria-label='Buscar producto']").set("Soda")
      assert_current_path(/q=Soda/, wait: 20)
      find("button.rh-cselect-trigger[aria-label='Filtrar por estado']").click
      find(".rh-cselect-option", text: "Inactivos").click
      assert_current_path(/status=inactive/, wait: 20)
      assert_selector "tr", text: "Soda"
      assert_no_selector "tr", text: "Bidón de agua de 20 L"
      within "tr", text: "Soda" do
        click_link "Editar"
      end
      within "dialog[open]" do
        check "Producto activo"
        click_button "Guardar cambios"
      end
      assert_no_selector "dialog[open]"
      assert product.reload.active?
      visit admin_products_path
      click_link "Actualizar precios"
      within "dialog[open]" do
        fill_in "Variación de precio (%)", with: "-10"
        click_button "Revisar cambios"
        assert_text "Soda"
        assert_text "$120,00"
        assert_text "$108,00"
        click_button "Confirmar cambios"
      end
      assert_no_selector "dialog[open]"
      assert_equal 108, product.reload.price
      page.driver.browser.manage.window.resize_to(390, 844)
      visit admin_products_path
      assert page.evaluate_script("document.documentElement.scrollWidth <= document.documentElement.clientWidth")
      click_link "Agregar producto", match: :first
      assert_selector "dialog[open]"
      assert page.evaluate_script("document.querySelector('dialog[open]').scrollWidth <= document.querySelector('dialog[open]').clientWidth")
    end
  end
end
