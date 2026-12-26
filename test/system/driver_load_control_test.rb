require "application_system_test_case"

class DriverLoadControlTest < ApplicationSystemTestCase
  setup do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Carga móvil")
    @company = Company.create!(name: "Agua móvil", province_name: "Buenos Aires", business_type: "water_delivery",
      water_price_20l: 1000, water_price_12l: 600, load_control_mode: "informative")
    @driver = @company.users.create!(name: "Chofer", email_address: "load-mobile@test.com", password: "password123", role: "driver")
    @admin = @company.users.create!(name: "Admin", email_address: "load-mobile-admin@test.com", password: "password123", role: "admin")
    customer = @company.customers.create!(name: "Cliente", street: "Mitre", locality: locality,
      water_account_opening_known: true)
    @route = @company.delivery_routes.create!(scheduled_date: Date.current, driver: @driver, status: "published")
    @water = @company.products.find_by!(historical_key: "water_20l")
    @company.stops.create!(scheduled_date: Date.current, delivery_route: @route, customer: customer,
      water_planned_20l: 2, water_unit_price_20l: 1000, water_unit_price_12l: 600)
    Water::RecordRouteLoad.new(route: @route, actor: @admin, kind: "initial", origin: "Depósito",
      items: [ { product_id: @water.id, quantity: 2 } ]).call
    visit login_path
    fill_in "email_address", with: @driver.email_address
    fill_in "password", with: "password123"
    click_button "Ingresar"
    assert_text "Mis visitas"
  end

  test "Mi carga muestra cantidades sin agregar pestaña y cabe en tres tamaños móviles" do
    find(".driver-quick-actions summary").click
    click_button "Mi carga"
    assert_selector "dialog[open]"
    assert_text "Cargado 2 · Entregado 0 · Disponible 2"
    [ [ 320, 640 ], [ 375, 840 ], [ 390, 844 ] ].each do |width, height|
      page.driver.browser.manage.window.resize_to(width, height)
      assert page.evaluate_script("document.documentElement.scrollWidth <= window.innerWidth")
      assert page.evaluate_script("document.querySelector('dialog[open]').getBoundingClientRect().width <= window.innerWidth")
    end
  end

  test "reposición offline proyecta carga y sincroniza una sola vez" do
    browser = page.driver.browser
    browser.execute_cdp("Network.enable")
    browser.execute_cdp("Network.emulateNetworkConditions", offline: true, latency: 0, downloadThroughput: 0, uploadThroughput: 0)
    find(".driver-quick-actions summary").click
    click_button "Mi carga"
    within "dialog[open]" do
      find("[data-driver-pwa-target=loadReplenishment] summary").click
      find("[data-load-product-id='#{@water.id}']").set("3")
      click_button "Guardar movimiento"
    end
    assert_text "Disponible 5"
    assert_text "Cantidades proyectadas"
    browser.execute_cdp("Network.emulateNetworkConditions", offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: -1)
    page.execute_script("window.dispatchEvent(new Event('online'))")
    assert_text "Cantidades confirmadas por el servidor", wait: 25
    assert_equal 1, @route.route_load_movements.where(kind: "replenishment").count
    assert_equal 5, Water::RouteLoad.new(@route).summary[:products].find { |item| item[:id] == @water.id }[:available]
  ensure
    browser&.execute_cdp("Network.emulateNetworkConditions", offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: -1)
  end
end
