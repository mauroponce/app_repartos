require "application_system_test_case"

class TrackingManagementTest < ApplicationSystemTestCase
  test "filters follow live visit changes and fit desktop and mobile" do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Seguimiento")
    company = Company.create!(name: "Agua", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 5000, water_price_12l: 3000)
    admin = company.users.create!(name: "Admin", email_address: "tracking-screen@test.com", password: "Password123!", role: "admin")
    driver = company.users.create!(name: "Repartidor", email_address: "tracking-driver@test.com", password: "Password123!", role: "driver")
    customer = company.customers.create!(name: "Cliente Prueba", street: "Mitre", locality: locality)
    route = company.delivery_routes.create!(scheduled_date: Date.current, driver: driver, status: "published")
    stop = company.stops.create!(scheduled_date: Date.current, customer: customer, delivery_route: route, status: "pending")

    visit login_path
    fill_in "email_address", with: admin.email_address
    fill_in "password", with: "Password123!"
    click_button "Ingresar"
    assert_current_path admin_planning_path
    visit admin_tracking_path(date: Date.current)
    assert_text "Cliente Prueba"
    assert page.evaluate_script("document.querySelector('#tracking-stops').getBoundingClientRect().top < window.innerHeight")
    page.save_screenshot(Rails.root.join("tmp/tracking-desktop.png"))

    fill_in "search", with: "Prueba"
    assert_selector "#tracking-count", text: "1 visita encontrada"
    assert_current_path(/search=Prueba/)
    click_link "Limpiar filtros"
    assert_text "Cliente Prueba"
    assert_no_link "Limpiar filtros"
    select "Pendiente", from: "visit_status"
    assert_text "1 visita encontrada"
    assert_current_path(/visit_status=pending/)
    stop.update!(status: "delivered", completed_at: Time.current)
    page.execute_script("Turbo.renderStreamMessage('<turbo-stream action=\"update\" target=\"tracking-refresh-signal\"><template>1</template></turbo-stream>')")
    assert_text "No hay visitas que coincidan con los filtros"
    select "Entregado", from: "visit_status"
    assert_text "Cliente Prueba"
    assert_equal 1, page.all("#tracking-stop-#{stop.id}").size

    page.driver.browser.manage.window.resize_to(390, 844)
    assert_text "Rendición del día"
    page.save_screenshot(Rails.root.join("tmp/tracking-mobile.png"))
  end
end
