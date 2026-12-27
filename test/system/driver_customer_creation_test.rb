require "application_system_test_case"

class DriverCustomerCreationTest < ApplicationSystemTestCase
  setup do
    @locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Móvil clientes")
    @company = Company.create!(name: "Agua móvil", province_name: "Buenos Aires", business_type: "water_delivery",
      water_price_20l: 1000, water_price_12l: 600, driver_customer_creation_enabled: true,
      driver_customer_recurrence_enabled: true, driver_orders_enabled: true, driver_spontaneous_sales_enabled: true)
    @driver = @company.users.create!(name: "Chofer", email_address: "driver-new-customer-mobile@test.com",
      password: "password123", role: "driver")
    @route = @company.delivery_routes.create!(scheduled_date: Date.current, driver: @driver, status: "published")
    @product = @company.products.create!(name: "Pack sin envase", price: 1200, sale_unit: "pack")
    page.driver.browser.manage.window.resize_to(375, 840)
    visit login_path
    fill_in "email_address", with: @driver.email_address
    fill_in "password", with: "password123"
    click_button "Ingresar"
    assert_button "+ Nuevo pedido"
  end

  test "alta online seguida de pedido futuro sin ubicación" do
    open_new_customer(name: "Luz Nueva", phone: "1155557788")
    within '[data-driver-pwa-target="newCustomerDialog"]' do
      click_button "Programar pedido"
    end
    within '[data-driver-pwa-target="opportunityDialog"]' do
      find("[data-opportunity-product-id='#{@product.id}']").set("2")
      page.execute_script("const input = document.querySelector('[data-driver-pwa-target=opportunityDate]'); input.value = arguments[0]; input.dispatchEvent(new Event('change', { bubbles: true }))", (Date.current + 2.days).iso8601)
      click_button "Guardar pedido"
    end
    customer = wait_for_customer("Luz Nueva")
    stop = wait_for_stop(customer, Date.current + 2.days)
    assert_equal "unlocated", customer.location_status
    assert_equal @driver, customer.created_by
    assert_equal 2, stop.stop_product_lines.find_by!(product: @product).planned_quantity
    assert_nil stop.delivery_route_id
  end

  test "alta offline seguida de venta conserva relación y sincroniza una sola vez" do
    browser = page.driver.browser
    browser.execute_cdp("Network.enable")
    browser.execute_cdp("Network.emulateNetworkConditions", offline: true, latency: 0, downloadThroughput: 0, uploadThroughput: 0)
    open_new_customer(name: "Rosa Offline", phone: "1155558899")
    within '[data-driver-pwa-target="newCustomerDialog"]' do
      click_button "Vender ahora"
    end
    within '[data-driver-pwa-target="opportunityDialog"]' do
      find("[data-opportunity-product-id='#{@product.id}']").set("1")
      find('[data-driver-pwa-target="opportunityCash"]').set("300")
      click_button "Registrar venta"
    end
    assert_text "Sin confirmar"
    pending = page.evaluate_async_script <<~JS
      const done = arguments[arguments.length - 1];
      import('lib/offline_db').then(async ({ OfflineDB }) => done((await OfflineDB.listOperations()).map((op) => ({
        action: op.action_type, customer: op.payload?.customer_id, parent: op.payload?.customer_creation_operation_id
      }))));
    JS
    assert_equal [ "create_customer", "create_sale" ], pending.map { |op| op.fetch("action") }
    assert_nil pending.first["parent"]
    assert pending.last.fetch("customer").start_with?("local:")
    find('button[aria-label="Día siguiente"]').click
    browser.execute_cdp("Network.emulateNetworkConditions", offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: -1)
    page.execute_script("window.dispatchEvent(new Event('online'))")
    customer = wait_for_customer("Rosa Offline")
    stop = wait_for_stop(customer, Date.current)
    assert_equal "delivered", stop.status
    assert_equal 300, customer.water_payments.sole.amount
    page.execute_script("document.querySelector('[data-controller=driver-pwa]') && window.Stimulus.getControllerForElementAndIdentifier(document.querySelector('[data-controller=driver-pwa]'), 'driver-pwa').syncNow()")
    assert_equal 1, @company.customers.where(name: "Rosa Offline").count
    assert_equal 1, @company.stops.where(customer: customer).count
  ensure
    browser&.execute_cdp("Network.emulateNetworkConditions", offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: -1)
  end

  test "alta rápida permite primera venta de soda con envases históricos desconocidos" do
    type = @company.returnable_container_types.create!(name: "Sifón")
    soda = @company.products.create!(name: "Soda", price: 1200, sale_unit: "unit",
      returnable_container_type: type, containers_per_unit: 1)
    page.evaluate_async_script <<~JS
      const done = arguments[arguments.length - 1];
      window.Stimulus.getControllerForElementAndIdentifier(document.querySelector('[data-controller="driver-pwa"]'), 'driver-pwa').loadOpportunityCatalog().then(done);
    JS
    open_new_customer(name: "Soda Nueva", phone: "1155550011")
    within '[data-driver-pwa-target="newCustomerDialog"]' do
      click_button "Vender ahora"
    end
    within '[data-driver-pwa-target="opportunityDialog"]' do
      find("[data-opportunity-product-id='#{soda.id}']").set("2")
      click_button "Registrar venta"
    end
    customer = wait_for_customer("Soda Nueva")
    stop = wait_for_stop(customer, Date.current)
    assert_equal "delivered", stop.status
    balance = customer.customer_container_balances.find_by!(returnable_container_type: type)
    assert_equal 2, balance.quantity
    assert_not balance.opening_known?
  end

  test "muestra coincidencia y permite usar el cliente existente" do
    existing = @company.customers.create!(name: "Eva Pérez", street: "Belgrano", locality: @locality,
      phone: "1155559900", water_account_opening_known: true)
    page.evaluate_async_script <<~JS
      const done = arguments[arguments.length - 1];
      const element = document.querySelector('[data-controller=driver-pwa]');
      window.Stimulus.getControllerForElementAndIdentifier(element, 'driver-pwa').loadOpportunityCatalog().then(done);
    JS
    open_new_customer(name: "Otra Eva", phone: "1155559900", save: false)
    within '[data-driver-pwa-target="newCustomerDialog"]' do
      assert_text "¿Ya existe?"
      click_button "Eva Pérez"
    end
    assert_selector '[data-driver-pwa-target="opportunityDialog"][open]'
    assert_text "Eva Pérez"
    assert_equal 1, @company.customers.count
    assert_equal existing.id, @company.customers.sole.id
  end

  test "conflicto entre repartidores conserva el pedido offline y permite vincularlo" do
    browser = page.driver.browser
    browser.execute_cdp("Network.enable")
    browser.execute_cdp("Network.emulateNetworkConditions", offline: true, latency: 0, downloadThroughput: 0, uploadThroughput: 0)
    open_new_customer(name: "Nora Compartida", phone: "1155552211")
    within '[data-driver-pwa-target="newCustomerDialog"]' do
      click_button "Programar pedido"
    end
    within '[data-driver-pwa-target="opportunityDialog"]' do
      find("[data-opportunity-product-id='#{@product.id}']").set("1")
      page.execute_script("document.querySelector('[data-driver-pwa-target=opportunityDate]').value = arguments[0]", (Date.current + 1.day).iso8601)
      click_button "Guardar pedido"
    end
    existing = @company.customers.create!(name: "Nora Compartida", street: "Belgrano", street_number: "123",
      locality: @locality, phone: "1155552211", water_account_opening_known: true)
    browser.execute_cdp("Network.emulateNetworkConditions", offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: -1)
    page.execute_script("window.dispatchEvent(new Event('online'))")
    assert_button "Resolver alta", wait: 25
    click_button "Resolver alta"
    within '[data-driver-pwa-target="newCustomerDialog"]' do
      click_button "Nora Compartida"
    end
    stop = wait_for_stop(existing, Date.current + 1.day)
    assert_nil stop.delivery_route_id
    assert_equal 1, @company.customers.where(name: "Nora Compartida").count
  ensure
    browser&.execute_cdp("Network.emulateNetworkConditions", offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: -1)
  end

  test "administración vincula alta rechazada y el teléfono sincroniza el pedido dependiente" do
    browser = page.driver.browser
    browser.execute_cdp("Network.enable")
    browser.execute_cdp("Network.emulateNetworkConditions", offline: true, latency: 0, downloadThroughput: 0, uploadThroughput: 0)
    open_new_customer(name: "Ana Compartida", phone: "1155553311")
    within '[data-driver-pwa-target="newCustomerDialog"]' do
      click_button "Programar pedido"
    end
    within '[data-driver-pwa-target="opportunityDialog"]' do
      find("[data-opportunity-product-id='#{@product.id}']").set("1")
      page.execute_script("document.querySelector('[data-driver-pwa-target=opportunityDate]').value = arguments[0]", (Date.current + 1.day).iso8601)
      click_button "Guardar pedido"
    end
    existing = @company.customers.create!(name: "Ana Compartida", street: "Belgrano", street_number: "123",
      locality: @locality, phone: "1155553311", water_account_opening_known: true)
    browser.execute_cdp("Network.emulateNetworkConditions", offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: -1)
    page.execute_script("window.dispatchEvent(new Event('online'))")
    assert_button "Resolver alta", wait: 25
    rejected = @company.sync_operations.find_by!(action: "create_customer", status: "rejected")
    admin = @company.users.create!(name: "Administradora", email_address: "admin-phone-resolution@test.com",
      password: "password123", role: "admin")
    Capybara.using_session(:admin_phone_resolution) do
      visit login_path
      fill_in "email_address", with: admin.email_address
      fill_in "password", with: "password123"
      click_button "Ingresar"
      assert_current_path admin_planning_path, wait: 20
      visit admin_sync_operations_path
      assert_text "Alta de cliente"
      visit admin_sync_operation_path(rejected)
      select "Ana Compartida", from: "Cliente"
      fill_in "Motivo", with: "Domicilio y teléfono verificados"
      click_button "Vincular cliente"
      assert_text "Domicilio y teléfono verificados"
    end
    page.execute_script("window.Stimulus.getControllerForElementAndIdentifier(document.querySelector('[data-controller=driver-pwa]'), 'driver-pwa').syncNow()")
    stop = wait_for_stop(existing, Date.current + 1.day)
    assert_equal existing.id, stop.customer_id
    assert_equal "link_customer", rejected.reload.resolution_decision
  ensure
    browser&.execute_cdp("Network.emulateNetworkConditions", offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: -1)
  end

  test "descartar un alta rechazada archiva el pedido dependiente en el teléfono" do
    browser = page.driver.browser
    browser.execute_cdp("Network.enable")
    browser.execute_cdp("Network.emulateNetworkConditions", offline: true, latency: 0, downloadThroughput: 0, uploadThroughput: 0)
    open_new_customer(name: "Berta Compartida", phone: "1155554411")
    within '[data-driver-pwa-target="newCustomerDialog"]' do
      click_button "Programar pedido"
    end
    within '[data-driver-pwa-target="opportunityDialog"]' do
      find("[data-opportunity-product-id='#{@product.id}']").set("1")
      page.execute_script("document.querySelector('[data-driver-pwa-target=opportunityDate]').value = arguments[0]", (Date.current + 1.day).iso8601)
      click_button "Guardar pedido"
    end
    @company.customers.create!(name: "Berta Compartida", street: "Belgrano", street_number: "123",
      locality: @locality, phone: "1155554411", water_account_opening_known: true)
    browser.execute_cdp("Network.emulateNetworkConditions", offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: -1)
    page.execute_script("window.dispatchEvent(new Event('online'))")
    assert_button "Resolver alta", wait: 25
    rejected = @company.sync_operations.find_by!(action: "create_customer", status: "rejected")
    admin = @company.users.create!(name: "Administradora", email_address: "admin-discard-phone@test.com",
      password: "password123", role: "admin")
    Capybara.using_session(:admin_discard_phone) do
      visit login_path
      fill_in "email_address", with: admin.email_address
      fill_in "password", with: "password123"
      click_button "Ingresar"
      assert_current_path admin_planning_path, wait: 20
      visit admin_sync_operation_path(rejected)
      fill_in "Motivo de la resolución", with: "Pedido cancelado por el cliente"
      click_button "Descartar con motivo"
    end
    page.execute_script("window.Stimulus.getControllerForElementAndIdentifier(document.querySelector('[data-controller=driver-pwa]'), 'driver-pwa').syncNow()")
    assert_text "Al día", wait: 20
    assert_equal 0, @company.sync_operations.where(action: "create_order").count
    archived = page.evaluate_async_script <<~JS
      const done = arguments[arguments.length - 1];
      import('lib/offline_db').then(async ({ OfflineDB }) => done((await OfflineDB.listArchivedCustomerDependents()).length));
    JS
    assert_equal 1, archived
    click_button "Incidencias"
    page.execute_script("document.querySelector('.driver-issue-history').open = true")
    assert_text "Pedido cancelado por el cliente"
  ensure
    browser&.execute_cdp("Network.emulateNetworkConditions", offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: -1)
  end

  test "formulario cabe en 320 y 390 píxeles" do
    click_button "+ Nuevo pedido"
    click_button "+ Nuevo cliente"
    [ [ 320, 640 ], [ 390, 844 ] ].each do |width, height|
      page.driver.browser.manage.window.resize_to(width, height)
      assert page.evaluate_script("document.documentElement.scrollWidth <= window.innerWidth")
      assert page.evaluate_script("document.querySelector('[data-driver-pwa-target=newCustomerDialog]').getBoundingClientRect().width <= window.innerWidth")
      assert_button "Guardar cliente"
    end
  end

  private

  def open_new_customer(name:, phone:, save: true)
    click_button "+ Nuevo pedido"
    click_button "+ Nuevo cliente"
    within '[data-driver-pwa-target="newCustomerDialog"]' do
      fill_in "Nombre y apellido o razón social", with: name
      fill_in "Domicilio", with: "Belgrano"
      find('[data-driver-pwa-target="newCustomerNumber"]').set("123")
      page.execute_script(<<~JS)
        const select = document.querySelector('[data-driver-pwa-target="newCustomerLocality"]');
        const option = Array.from(select.options).find((item) => item.textContent.includes('Móvil clientes'));
        if (!option) throw new Error('No se descargó la localidad');
        select.value = option.value;
        select.dispatchEvent(new Event('change', { bubbles: true }));
      JS
      fill_in "Teléfono (opcional)", with: phone
      click_button "Guardar cliente" if save
    end
    assert_text "Guardado en el teléfono" if save
  end

  def wait_for_customer(name)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 30
    sleep 0.1 until @company.customers.exists?(name: name) || Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
    assert @company.customers.exists?(name: name), page.text
    @company.customers.find_by!(name: name)
  end

  def wait_for_stop(customer, date)
    scope = @company.stops.where(customer: customer, scheduled_date: date)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 30
    sleep 0.1 until scope.exists? || Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
    assert scope.exists?, page.text
    scope.sole
  end
end
