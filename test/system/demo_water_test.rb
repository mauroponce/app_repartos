require "application_system_test_case"

class DemoWaterTest < ApplicationSystemTestCase
  test "administración y repartidor pueden operar la demo de agua" do
    Demo::Commercial::LOCALITY_IDS.each_with_index do |georef_id, index|
      Locality.find_or_create_by!(georef_id: georef_id) do |locality|
        locality.assign_attributes(province_code: "AR-B", province_name: "Buenos Aires",
          department_name: "Zona Sur", name: index == 3 ? "Adrogué" : "Localidad #{index}",
          latitude: index == 3 ? -34.797373 : -34.75 - index * 0.01,
          longitude: index == 3 ? -58.388453 : -58.4 + index * 0.01)
      end
    end
    Locality.find_or_create_by!(georef_id: Demo::Commercial::WATER_LOCALITY_ID) do |locality|
      locality.assign_attributes(province_code: "AR-B", province_name: "Buenos Aires",
        department_name: "Morón", name: "Morón", latitude: -34.651058, longitude: -58.621854)
    end
    company = Demo::Commercial.prepare!(profile: "water", admin_email: "admin-agua@demo.rutahoy.test",
      admin_password: "password123", driver_password: "driverpassword123")
    screenshots = Rails.root.join("tmp", "screenshots", "demo-water")
    FileUtils.mkdir_p(screenshots)

    visit login_path
    fill_in "email_address", with: "admin-agua@demo.rutahoy.test"
    fill_in "password", with: "password123"
    click_button "Ingresar"
    assert_current_path admin_planning_path
    visit admin_planning_path(date: Date.current)
    assert_text "90 paradas"
    assert_equal 90, company.customers.count
    today = company.delivery_routes.minimum(:scheduled_date)
    assert_equal 90, company.stops.where(scheduled_date: today).count
    assert_equal 2, company.stops.where(scheduled_date: today + 1).count
    assert_equal 72, company.customer_schedules.active.count
    assert_equal 3, company.delivery_routes.count
    assert_selector ".rh-pin", minimum: 20, wait: 15
    save_screenshot(screenshots.join("planificacion.png"))
    visit admin_tracking_path(date: Date.current)
    assert_selector "h1", text: "Repartos"
    save_screenshot(screenshots.join("seguimiento.png"))
    visit admin_water_accounts_path
    assert_current_path admin_customers_path
    assert_text "Clientes"
    save_screenshot(screenshots.join("clientes-desktop.png"))
    visit admin_water_account_path(company.customers.first)
    assert_current_path history_admin_customer_path(company.customers.first)
    assert_text "Historial de movimientos"
    save_screenshot(screenshots.join("historial-cliente-desktop.png"))
    visit admin_water_accounts_path
    page.driver.browser.manage.window.resize_to(390, 844)
    save_screenshot(screenshots.join("clientes-mobile.png"))
    visit admin_water_account_path(company.customers.first)
    assert_text "Historial de movimientos"
    save_screenshot(screenshots.join("historial-cliente-mobile.png"))

    using_session(:driver) do
      visit login_path
      fill_in "email_address", with: "chofer1@demo.rutahoy.test"
      fill_in "password", with: "driverpassword123"
      click_button "Ingresar"
      assert_current_path driver_today_path
      selected_stop_id = first("button.driver-stop")["data-stop-id"]
      first("button.driver-stop").click
      assert_text "Consumo habitual", wait: 30
      estimate = page.evaluate_script("window.Stimulus.getControllerForElementAndIdentifier(document.querySelector('[data-controller=driver-pwa]'), 'driver-pwa').findStop(#{selected_stop_id}).estimated_sale")
      assert_equal 21_000, estimate.to_f
      save_screenshot(screenshots.join("repartidor-desktop.png"))
      page.driver.browser.manage.window.resize_to(390, 844)
      save_screenshot(screenshots.join("repartidor.png"))
      first(:button, "Registrar venta").click
      within "dialog" do
        assert_text "Productos entregados"
        assert_text "Bidón de agua de 20 L"
        assert_text "Total pendiente"
        save_screenshot(screenshots.join("cobro-repartidor-mobile.png"))
        find("[data-driver-pwa-target='waterCash']").set("7000")
        find("[data-driver-pwa-target='closureSubmit']").click
      end
      assert_no_selector "dialog[open]"
      check "Ver realizadas"
      find("button[data-stop-id='#{selected_stop_id}']").click
      assert_text "Cierre registrado"
      assert_equal "confirmed", company.water_payments.order(:id).last.status
    end

    transfer = company.water_payments.find_by!(method: "transfer", status: "pending")
    visit admin_water_account_path(transfer.customer)
    assert_text "transferencia pendiente"
    within(".wa-pending-item", text: transfer.reference) { click_button "Confirmar" }
    assert_text "Transferencia revisada."
    assert_equal "confirmed", transfer.reload.status
    assert transfer.reviewed_at.present?
  end
end
