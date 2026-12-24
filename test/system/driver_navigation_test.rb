require "application_system_test_case"

class DriverNavigationTest < ApplicationSystemTestCase
  setup do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Navegación")
    company = Company.create!(name: "Repartos", province_name: "Buenos Aires")
    driver = company.users.create!(name: "Ana Repartidora", email_address: "navigation-driver@test.com", password: "password123", role: "driver")
    first = company.customers.create!(name: "Cliente pendiente", street: "Mitre", locality: locality, latitude: -34.6, longitude: -58.4)
    second = company.customers.create!(name: "Cliente atendido", street: "Belgrano", locality: locality, latitude: -34.61, longitude: -58.41)
    unlocated = company.customers.create!(name: "Cliente sin ubicación", street: "Sarmiento", locality: locality)
    @route = company.delivery_routes.create!(scheduled_date: Date.current, driver: driver, status: "published", departure_time: "09:00")
    company.stops.create!(customer: first, delivery_route: @route, scheduled_date: Date.current, position: 1)
    company.stops.create!(customer: second, delivery_route: @route, scheduled_date: Date.current, position: 2).update_columns(status: "delivered")
    company.stops.create!(customer: unlocated, delivery_route: @route, scheduled_date: Date.current, position: 3)
    route2 = company.delivery_routes.create!(scheduled_date: Date.current, driver: driver, status: "published", departure_time: "10:00")
    company.stops.create!(customer: first, delivery_route: route2, scheduled_date: Date.current)
    page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: 375, height: 840, deviceScaleFactor: 1, mobile: true)
    visit login_path
    fill_in "email_address", with: driver.email_address
    fill_in "password", with: "password123"
    click_button "Ingresar"
    assert_text "Cliente pendiente"
    page.save_screenshot(Rails.root.join("tmp", "driver-navigation-mobile.png")) if ENV["RUTAHOY_MOBILE_SCREENSHOT"]
  end

  test "navega entre secciones y filtra las paradas de cada vuelta" do
    assert_button "Pendientes 2"
    assert_no_text "Cliente atendido"
    click_button "Con resultado 1"
    assert_text "Cliente atendido"
    assert_no_text "Cliente pendiente"
    click_button "Todas 3"
    assert_text "Cliente sin ubicación"
    click_button "Cliente pendiente"
    assert_button "Cerrar parada"
    page.save_screenshot(Rails.root.join("tmp", "driver-stop-mobile.png")) if ENV["RUTAHOY_MOBILE_SCREENSHOT"]
    click_button "Volver"
    find('select[aria-label="Seleccionar vuelta"]').select "Vuelta 2"
    assert_button "Todas 1"
    click_button "Mi ruta"
    assert_text "Próxima parada"
    click_button "Incidencias"
    assert_text "No tenés incidencias"
    click_button "Paradas"
    assert_selector 'button[data-section="stops"][aria-pressed="true"]'
    assert_equal "Vuelta 2", find('select[aria-label="Seleccionar vuelta"] option:checked').text
    assert page.evaluate_script("document.documentElement.scrollWidth <= window.innerWidth")
  end

  test "mapa muestra la vuelta y conserva en el listado visitas sin coordenadas" do
    click_button "Ver mapa"
    assert_selector ".maplibregl-map", wait: 20
    assert_selector ".rh-pin.is-route", count: 2, wait: 20
    assert_selector ".rh-pin.is-attended", count: 1
    assert_selector ".rh-pin.is-route:not(.is-attended)", text: "1"
    assert_text "Cliente sin ubicación"
    find('select[aria-label="Seleccionar vuelta"]').select "Vuelta 2"
    assert_selector ".rh-pin.is-route", count: 1, wait: 20
    click_button "Ocultar mapa"
    assert_no_selector ".maplibregl-map"
  end
end
