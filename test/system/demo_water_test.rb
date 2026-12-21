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
    company = Demo::Commercial.prepare!(profile: "water", admin_email: "admin-agua@demo.rutahoy.test",
      admin_password: "password123", driver_password: "driverpassword123")
    screenshots = Rails.root.join("marketing", "presentacion-comercial", "capturas", "agua")
    FileUtils.mkdir_p(screenshots)

    visit login_path
    fill_in "email_address", with: "admin-agua@demo.rutahoy.test"
    fill_in "password", with: "password123"
    click_button "Ingresar"
    assert_current_path admin_planning_path
    visit admin_planning_path(date: Date.current)
    assert_text company.name
    assert_selector ".rh-pin", minimum: 90, wait: 15
    save_screenshot(screenshots.join("planificacion.png"))
    visit admin_tracking_path(date: Date.current)
    assert_text "Seguimiento"
    save_screenshot(screenshots.join("seguimiento.png"))

    using_session(:driver) do
      visit login_path
      fill_in "email_address", with: "chofer1@demo.rutahoy.test"
      fill_in "password", with: "driverpassword123"
      click_button "Ingresar"
      assert_current_path driver_today_path
      assert_text "bidones", wait: 30
      save_screenshot(screenshots.join("repartidor.png"))
      first(:button, "Cerrar parada").click
      within "dialog" do
        click_button "Cobré todo"
        payment = find("[data-driver-pwa-target='paymentMethod']", visible: :all)
        page.execute_script("arguments[0].value = 'cash'; arguments[0].dispatchEvent(new Event('change', { bubbles: true }))", payment)
        click_button "Guardar cierre"
      end
      assert_text "Cierre registrado"
    end
  end
end
