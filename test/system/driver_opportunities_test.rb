require "application_system_test_case"

class DriverOpportunitiesTest < ApplicationSystemTestCase
  setup do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Móvil oportunidades")
    @company = Company.create!(name: "Agua móvil", province_name: "Buenos Aires", business_type: "water_delivery",
      water_price_20l: 1000, water_price_12l: 600,
      driver_orders_enabled: true, driver_spontaneous_sales_enabled: true)
    @driver = @company.users.create!(name: "Chofer", email_address: "opportunities-mobile@test.com", password: "password123", role: "driver")
    @planned_customer = @company.customers.create!(name: "Cliente programado", street: "Mitre", locality: locality,
      water_account_opening_known: true)
    @new_customer = @company.customers.create!(name: "Cliente espontáneo", street: "Belgrano", locality: locality,
      phone: "1155550000", water_account_opening_known: true)
    @product = @company.products.create!(name: "Pack sin envase", price: 1200, sale_unit: "pack")
    @new_customer.customer_products.create!(company: @company, product: @product, special_price: 1000)
    @route = @company.delivery_routes.create!(scheduled_date: Date.current, driver: @driver, status: "published")
    @stop = @company.stops.create!(customer: @planned_customer, delivery_route: @route, scheduled_date: Date.current,
      water_unit_price_20l: 1000, water_unit_price_12l: 600)
    page.driver.browser.manage.window.resize_to(375, 840)
    visit login_path
    fill_in "email_address", with: @driver.email_address
    fill_in "password", with: "password123"
    click_button "Ingresar"
    assert_button "+ Nuevo pedido"
  end

  test "programa pedido futuro desde la lista" do
    click_button "+ Nuevo pedido"
    within ".driver-opportunity-dialog" do
      fill_in "Cliente existente", with: "115555"
      click_button "Cliente espontáneo"
      find("[data-opportunity-product-id='#{@product.id}']").set("2")
      page.execute_script("const input = document.querySelector('[data-driver-pwa-target=opportunityDate]'); input.value = arguments[0]; input.dispatchEvent(new Event('change', { bubbles: true }))", (Date.current + 2.days).iso8601)
      find('[data-driver-pwa-target="opportunityNotes"]').set("Tocar timbre")
      click_button "Guardar pedido"
    end
    stop = wait_for_stop(Date.current + 2.days)
    assert_text "Al día", wait: 20
    assert_nil stop.delivery_route_id
    assert_equal 2, stop.stop_product_lines.find_by!(product: @product).planned_quantity
    assert_equal "Tocar timbre", stop.notes
  end

  test "venta espontánea conserva la visita programada y rinde cobro" do
    click_button "+ Nuevo pedido"
    within ".driver-opportunity-dialog" do
      click_button "Entregar ahora"
      fill_in "Cliente existente", with: "Belgrano"
      click_button "Cliente espontáneo"
      find("[data-opportunity-product-id='#{@product.id}']").set("2")
      find('[data-driver-pwa-target="opportunityCash"]').set("500")
      click_button "Registrar venta"
    end
    sale = wait_for_stop(Date.current)
    assert_text "Al día", wait: 20
    assert_equal "delivered", sale.status
    assert_equal @route.id, sale.delivery_route_id
    assert_equal 2000, sale.water_delivered_value
    assert_equal 500, sale.water_payments.where(method: "cash").sole.amount
    assert_equal "pending", @stop.reload.status
  end

  test "ofrece la visita pendiente existente" do
    click_button "+ Nuevo pedido"
    within ".driver-opportunity-dialog" do
      click_button "Entregar ahora"
      fill_in "Cliente existente", with: "programado"
      click_button "Cliente programado"
      assert_text "Ya hay una visita pendiente"
      click_button "Usar visita"
    end
    assert_selector "[data-driver-detail-backdrop]:not([hidden])"
    assert_text "Cliente programado"
    assert_equal 1, @company.stops.where(customer: @planned_customer).count
  end

  test "guarda pedido offline al cambiar de fecha y sincroniza una vez" do
    browser = page.driver.browser
    browser.execute_cdp("Network.enable")
    browser.execute_cdp("Network.emulateNetworkConditions", offline: true, latency: 0, downloadThroughput: 0, uploadThroughput: 0)
    click_button "+ Nuevo pedido"
    within ".driver-opportunity-dialog" do
      fill_in "Cliente existente", with: "espontáneo"
      click_button "Cliente espontáneo"
      find("[data-opportunity-product-id='#{@product.id}']").set("1")
      page.execute_script("const input = document.querySelector('[data-driver-pwa-target=opportunityDate]'); input.value = arguments[0]; input.dispatchEvent(new Event('change', { bubbles: true }))", (Date.current + 1.day).iso8601)
      click_button "Guardar pedido"
    end
    assert_text "Sin confirmar"
    find('button[aria-label="Día siguiente"]').click
    assert_text "Pedido · Cliente espontáneo"
    browser.execute_cdp("Network.emulateNetworkConditions", offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: -1)
    page.execute_script("window.dispatchEvent(new Event('online'))")
    wait_for_stop(Date.current + 1.day)
    assert_text "Al día", wait: 25
    assert_equal 1, @company.stops.where(customer: @new_customer, scheduled_date: Date.current + 1.day).count
  ensure
    browser&.execute_cdp("Network.emulateNetworkConditions", offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: -1)
  end

  test "venta offline conserva cobro y no se duplica al reintentar" do
    browser = page.driver.browser
    browser.execute_cdp("Network.enable")
    browser.execute_cdp("Network.emulateNetworkConditions", offline: true, latency: 0, downloadThroughput: 0, uploadThroughput: 0)
    click_button "+ Nuevo pedido"
    within ".driver-opportunity-dialog" do
      click_button "Entregar ahora"
      fill_in "Cliente existente", with: "espontáneo"
      click_button "Cliente espontáneo"
      find("[data-opportunity-product-id='#{@product.id}']").set("1")
      find('[data-driver-pwa-target="opportunityCash"]').set("300")
      click_button "Registrar venta"
    end
    assert_text "Sin confirmar"
    pending = page.evaluate_async_script <<~JS
      const done = arguments[arguments.length - 1];
      import('lib/offline_db').then(async ({ OfflineDB }) => done((await OfflineDB.listOperations()).find((item) => item.action_type === 'create_sale')));
    JS
    assert_equal "300", pending.dig("payload", "payments", "cash")
    browser.execute_cdp("Network.emulateNetworkConditions", offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: -1)
    page.execute_script("window.dispatchEvent(new Event('online'))")
    wait_for_stop(Date.current)
    assert_text "Al día", wait: 25
    page.execute_script("document.querySelector('[data-controller=driver-pwa]') && window.Stimulus.getControllerForElementAndIdentifier(document.querySelector('[data-controller=driver-pwa]'), 'driver-pwa').syncNow()")
    assert_equal 1, @company.stops.where(customer: @new_customer, scheduled_date: Date.current).count
    assert_equal 300, @new_customer.water_payments.where(method: "cash").sole.amount
  ensure
    browser&.execute_cdp("Network.emulateNetworkConditions", offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: -1)
  end

  test "formulario cabe en anchos móviles" do
    click_button "+ Nuevo pedido"
    [ [ 320, 640 ], [ 390, 844 ] ].each do |width, height|
      page.driver.browser.manage.window.resize_to(width, height)
      assert page.evaluate_script("document.documentElement.scrollWidth <= window.innerWidth")
      assert page.evaluate_script("document.querySelector('.driver-opportunity-dialog').getBoundingClientRect().width <= window.innerWidth")
      assert_button "Guardar pedido"
    end
  end

  private

  def wait_for_stop(date)
    scope = @company.stops.where(customer: @new_customer, scheduled_date: date)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 25
    sleep 0.1 until scope.exists? || Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
    assert scope.exists?, page.text
    scope.sole
  end
end
