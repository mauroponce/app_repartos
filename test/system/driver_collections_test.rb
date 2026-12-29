require "application_system_test_case"

class DriverCollectionsTest < ApplicationSystemTestCase
  setup do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Cobros navegador")
    @company = Company.create!(name: "Agua cobranza móvil", province_name: "Buenos Aires",
      business_type: "water_delivery", water_price_20l: 1000, water_price_12l: 600,
      driver_independent_collections_enabled: true)
    @driver = @company.users.create!(name: "Chofer", email_address: "mobile-collection@test.com",
      password: "password123", role: "driver")
    admin = @company.users.create!(name: "Admin", email_address: "admin-mobile-collection@test.com",
      password: "password123", role: "admin")
    @customer = @company.customers.create!(name: "Cliente deudor", street: "Belgrano 100",
      phone: "1155550011", locality: locality, water_account_opening_known: true)
    planned = @company.customers.create!(name: "Cliente programado", street: "Mitre 200",
      locality: locality, water_account_opening_known: true)
    [ @customer, planned ].each do |customer|
      Water::AdjustAccount.new(customer: customer, actor: admin, amount: 2000, direction: "debit",
        reason: "Saldo de prueba", office_request_id: SecureRandom.uuid).call
    end
    @route = @company.delivery_routes.create!(driver: @driver, scheduled_date: Date.current, status: "published")
    @stop = @company.stops.create!(customer: planned, delivery_route: @route, scheduled_date: Date.current,
      water_unit_price_20l: 1000, water_unit_price_12l: 600)
    page.driver.browser.manage.window.resize_to(375, 840)
    visit login_path
    fill_in "email_address", with: @driver.email_address
    fill_in "password", with: "password123"
    click_button "Ingresar"
    assert_selector ".driver-quick-actions"
  end

  test "cobra offline desde búsqueda de clientes y sincroniza sin visita" do
    browser = page.driver.browser
    browser.execute_cdp("Network.enable")
    browser.execute_cdp("Network.emulateNetworkConditions", offline: true, latency: 0, downloadThroughput: 0, uploadThroughput: 0)
    find(".driver-quick-actions summary").click
    find("input[aria-label='Buscar nombre o domicilio']").set("deudor")
    assert_selector ".driver-quick-actions[open]"
    click_button "Registrar cobro"
    within '[data-driver-pwa-target="collectionDialog"]' do
      fill_in "Cliente", with: "1155550011"
      click_button "Cliente deudor"
      assert_text "Saldo confirmado: $2000.00"
      find('[data-driver-pwa-target="collectionCash"]').set("500")
      click_button "Guardar cobro"
    end
    assert_text "Cobro · Cliente deudor"
    assert_text "Guardado en el teléfono · sin confirmar"
    assert_equal 0, @company.stops.where(customer: @customer).count
    browser.execute_cdp("Network.emulateNetworkConditions", offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: -1)
    page.execute_script("window.dispatchEvent(new Event('online'))")
    assert_text "Cobro sincronizado · Cliente deudor", wait: 25
    assert_equal 500, wait_for_payment(@customer).amount
    assert_equal 1500, @customer.water_account_balance
  ensure
    browser&.execute_cdp("Network.emulateNetworkConditions", offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: -1)
  end

  test "abre cobranza desde detalle sin cerrar visita ni alterar productos" do
    open_driver_visit("Cliente programado")
    within "[data-driver-detail-backdrop]" do
      click_button "Registrar cobro"
    end
    within '[data-driver-pwa-target="collectionDialog"]' do
      assert_text "Cliente programado"
      [ [ 320, 640 ], [ 375, 840 ], [ 390, 844 ] ].each do |width, height|
        page.driver.browser.manage.window.resize_to(width, height)
        assert page.evaluate_script("document.documentElement.scrollWidth <= window.innerWidth")
        assert page.evaluate_script("document.querySelector('[data-driver-pwa-target=collectionDialog]').getBoundingClientRect().width <= window.innerWidth")
      end
      find('[data-driver-pwa-target="collectionTransfer"]').set("300")
      click_button "Guardar cobro"
    end
    assert_no_selector '[data-driver-pwa-target="collectionDialog"][open]'
    assert_text "Cobro sincronizado · Cliente programado", wait: 25
    assert_equal "pending", @stop.reload.status
    payment = wait_for_payment(@stop.customer)
    assert_nil payment.stop_id
    assert_equal "pending", payment.status
    assert_equal 0, @stop.water_container_movements.count
  end

  test "conserva comprobante de transferencia offline y lo adjunta al sincronizar" do
    browser = page.driver.browser
    browser.execute_cdp("Network.enable")
    browser.execute_cdp("Network.emulateNetworkConditions", offline: true, latency: 0, downloadThroughput: 0, uploadThroughput: 0)
    find(".driver-quick-actions summary").click
    click_button "Registrar cobro"
    Tempfile.create([ "comprobante", ".pdf" ]) do |file|
      within '[data-driver-pwa-target="collectionDialog"]' do
        fill_in "Cliente", with: "deudor"
        click_button "Cliente deudor"
        find('[data-driver-pwa-target="collectionTransfer"]').set("250")
        file.write("%PDF-1.4\ncomprobante de prueba")
        file.flush
        find('[data-driver-pwa-target="collectionReceipt"]').attach_file(file.path)
        click_button "Guardar cobro"
      end
      assert_text "Cobro · Cliente deudor"
    end
    evidence = page.evaluate_async_script <<~JS
      const done = arguments[arguments.length - 1];
      import('lib/offline_db').then(async ({ OfflineDB }) => done((await OfflineDB.listEvidences()).find((item) => item.kind === 'payment_receipt')?.blob?.size));
    JS
    assert_operator evidence, :>, 0
    browser.execute_cdp("Network.emulateNetworkConditions", offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: -1)
    page.execute_script("window.dispatchEvent(new Event('online'))")
    assert_text "Al día", wait: 25
    payment = wait_for_payment(@customer)
    assert_equal "pending", payment.status
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 25
    sleep 0.1 until payment.reload.receipt.attached? || Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
    assert payment.receipt.attached?
  ensure
    browser&.execute_cdp("Network.emulateNetworkConditions", offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: -1)
  end

  test "cobro offline rechazado conserva archivo al corregirse y vuelve al teléfono sin duplicados" do
    browser = page.driver.browser
    browser.execute_cdp("Network.enable")
    browser.execute_cdp("Network.emulateNetworkConditions", offline: true, latency: 0, downloadThroughput: 0, uploadThroughput: 0)
    find(".driver-quick-actions summary").click
    click_button "Registrar cobro"
    Tempfile.create([ "rechazado", ".pdf" ]) do |file|
      file.write("%PDF-1.4\ncomprobante original rechazado")
      file.flush
      within '[data-driver-pwa-target="collectionDialog"]' do
        fill_in "Cliente", with: "deudor"
        click_button "Cliente deudor"
        find('[data-driver-pwa-target="collectionTransfer"]').set("250")
        find('[data-driver-pwa-target="collectionReceipt"]').attach_file(file.path)
        click_button "Guardar cobro"
      end
      # Esperar la persistencia en IndexedDB antes de borrar el archivo temporal.
      assert_text "Guardado en el teléfono · sin confirmar"
    end
    Water::AdjustAccount.new(customer: @customer, actor: @company.admins.first, amount: 1900, direction: "credit",
      reason: "Ajuste mientras estaba sin conexión", office_request_id: SecureRandom.uuid).call
    browser.execute_cdp("Network.emulateNetworkConditions", offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: -1)
    page.execute_script("window.dispatchEvent(new Event('online'))")
    find('.driver-nav[data-section="issues"]').click
    assert_text "Cobro rechazado", wait: 25
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 25
    sleep 0.1 until @company.sync_operations.joins(:sync_operation_evidences).exists? || Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
    rejected = @company.sync_operations.find_by!(action: "collect_payment", status: "rejected")
    evidence = rejected.sync_operation_evidences.sole
    original_blob = evidence.file.blob_id
    Capybara.using_session(:administration) do
      visit login_path
      fill_in "email_address", with: @company.admins.first.email_address
      fill_in "password", with: "password123"
      click_button "Ingresar"
      assert_current_path admin_planning_path
      visit admin_sync_operation_path(rejected)
      assert_text "Ver archivo original"
      fill_in "Transferencia", with: "50"
      fill_in "Motivo de la resolución", with: "Importe cotejado con cliente y comprobante"
      click_button "Corregir y reintentar"
      assert_text "Resuelta por"
    end
    page.execute_script("window.dispatchEvent(new Event('online'))")
    assert_text "No tenés incidencias pendientes", wait: 25
    find("summary", text: "Historial de incidencias").click
    assert_text "Operación resuelta", wait: 25
    payment = @company.water_payments.sole
    assert_equal 50, payment.amount
    assert_equal original_blob, payment.receipt.blob_id
    assert_equal original_blob, evidence.reload.file.blob_id
    2.times { page.execute_script("window.dispatchEvent(new Event('online'))") }
    assert_equal 1, @company.water_payments.count
    assert_equal 2, @customer.water_account_entries.count
  ensure
    browser&.execute_cdp("Network.emulateNetworkConditions", offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: -1)
  end

  private

  def wait_for_payment(customer)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 25
    sleep 0.1 until customer.water_payments.exists? || Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
    assert customer.water_payments.exists?, page.text
    customer.water_payments.sole
  end
end
