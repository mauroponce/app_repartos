require "application_system_test_case"

class LocationAndCustomerNavigationTest < ApplicationSystemTestCase
  setup do
    @locality = Locality.create!(georef_id: "location-#{SecureRandom.hex(5)}", province_code: "AR-B", province_name: "Buenos Aires", name: "Banfield")
    @company = Company.create!(name: "Agua", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 5000, water_price_12l: 3000)
    @admin = @company.users.create!(name: "Admin", email_address: "location-#{SecureRandom.hex(5)}@example.test", password: "password123", role: "admin")
    @customer = @company.customers.create!(name: "Cliente Prueba", street: "Mitre", street_number: "100", locality: @locality, location_status: "unlocated")
    visit login_path
    fill_in "email_address", with: @admin.email_address
    fill_in "password", with: "password123"
    click_button "Ingresar"
    assert_current_path admin_planning_path
  end

  test "buscar ubicación aproximada sin WebGL conserva advertencia" do
    page.driver.browser.execute_cdp("Page.addScriptToEvaluateOnNewDocument", source: <<~JS)
      const original = HTMLCanvasElement.prototype.getContext;
      HTMLCanvasElement.prototype.getContext = function(type, ...args) {
        return type.startsWith('webgl') ? null : original.call(this, type, ...args);
      };
    JS
    visit edit_admin_customer_path(@customer)
    assert_text "No se pudo cargar el mapa"
    page.execute_script <<~JS
      const originalFetch = window.fetch;
      window.fetch = async (url, ...args) => String(url).includes("buscar-ubicacion") ? ({ ok: true, json: async () => ({ candidates: [{ display_name: 'Mitre 100, Banfield', match_detail: 'Coincidencia aproximada', latitude: -34.74, longitude: -58.40, location_status: 'needs_review', precision: 'street' }] }) }) : originalFetch(url, ...args);
    JS
    click_button "Buscar en el mapa"
    assert_button "Mitre 100, Banfield"
    assert_equal "", find("input[name='customer[latitude]']", visible: :all).value
    click_button "Mitre 100, Banfield"
    assert_text "Ubicación aproximada"
    assert_equal "0", find("input[name='manual_location_selected']", visible: :all).value
    click_button "Guardar cambios"
    assert_text "Cliente actualizado"
    assert_equal "needs_review", @customer.reload.location_status
    assert_equal "street", @customer.location_precision
    assert_in_delta(-34.74, @customer.latitude.to_f, 0.000001)
  end

  test "cambiar la dirección después de seleccionar un domicilio invalida el pin" do
    visit edit_admin_customer_path(@customer)
    page.execute_script <<~JS
      const originalFetch = window.fetch;
      window.fetch = async (url, ...args) => String(url).includes("buscar-ubicacion") ? ({ ok: true, json: async () => ({ candidates: [{ display_name: 'Mitre 100, Banfield', match_detail: 'Exacta', latitude: -34.74, longitude: -58.40, location_status: 'confirmed' }] }) }) : originalFetch(url, ...args);
    JS
    click_button "Buscar en el mapa"
    click_button "Mitre 100, Banfield"
    assert_equal "0", find("input[name='manual_location_selected']", visible: :all).value
    fill_in "customer[street]", with: "Belgrano"
    assert_equal "0", find("input[name='manual_location_selected']", visible: :all).value
    assert_equal "", find("input[name='customer[latitude]']", visible: :all).value
    click_button "Guardar cambios"
    assert_text "Cliente actualizado"
    assert_nil @customer.reload.coordinates
    assert_equal "unlocated", @customer.location_status
  end

  test "planificación muestra la lista cuando falla WebGL" do
    page.driver.browser.execute_cdp("Page.addScriptToEvaluateOnNewDocument", source: <<~JS)
      const original = HTMLCanvasElement.prototype.getContext;
      HTMLCanvasElement.prototype.getContext = function(type, ...args) {
        return type.startsWith('webgl') ? null : original.call(this, type, ...args);
      };
    JS
    visit admin_planning_path(tab: "all")
    assert_text "El mapa no está disponible"
    assert_link "Todas / Sin Asignar"
  end

  test "error al iniciar el mapa no bloquea el formulario del cliente" do
    page.driver.browser.execute_cdp("Page.addScriptToEvaluateOnNewDocument", source: <<~JS)
      const original = HTMLCanvasElement.prototype.getContext;
      HTMLCanvasElement.prototype.getContext = function(type, ...args) {
        if (type.startsWith('webgl')) throw new Error('Falló el inicio de WebGL');
        return original.call(this, type, ...args);
      };
    JS
    visit edit_admin_customer_path(@customer)
    assert_text "No se pudo cargar el mapa"
    fill_in "customer[street_number]", with: "120"
    click_button "Guardar cambios"
    assert_text "Cliente actualizado"
    assert_equal "120", @customer.reload.street_number
  end

  test "cuenta y envases navegan fuera del frame incluso con filtro" do
    visit admin_customers_path(q: "Mitre")
    click_link "Por confirmar", match: :first
    assert_selector "section[aria-label='Cuenta corriente']"
    visit admin_customers_path(q: "Mitre")
    within "tr", text: "Cliente Prueba" do
      find("button[aria-label='Acciones']").click
      click_link "Gestionar envases"
    end
    assert_text "Envases"
  end
end
