require "application_system_test_case"

class IntelligentReportsTest < ApplicationSystemTestCase
  setup do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Informe móvil")
    @company = Company.create!(name: "Agua del informe", province_name: "Buenos Aires", business_type: "water_delivery",
      water_price_20l: 1000, water_price_12l: 600)
    @admin = @company.users.create!(name: "Dueña", email_address: "report-system@test.com", password: "password123", role: "admin")
    driver = @company.users.create!(name: "Repartidor de prueba", email_address: "report-driver@test.com", password: "password123", role: "driver")
    date = Time.current.in_time_zone(@company.time_zone).to_date
    route = @company.delivery_routes.create!(driver: driver, scheduled_date: date, status: "published")
    customer = @company.customers.create!(name: "Cliente del informe", street: "Mitre", locality: locality, water_account_opening_known: true)
    stop = @company.stops.create!(customer: customer, delivery_route: route, scheduled_date: date, status: "delivered",
      water_planned_20l: 2, water_delivered_20l: 2, water_unit_price_20l: 1000, water_unit_price_12l: 600)
    Water::RecordSale.new(stop: stop, actor: driver).call
    @company.water_payments.create!(customer: customer, actor: driver, delivery_route: route, amount: 500,
      method: "cash", status: "confirmed", source: "driver", received_at: Time.current)
    @company.water_payments.create!(customer: customer, actor: driver, delivery_route: route, amount: 300,
      method: "transfer", status: "pending", source: "driver", received_at: Time.current)
    pending_customer = @company.customers.create!(name: "Cliente para repaso", street: "Belgrano", locality: locality)
    @company.stops.create!(customer: pending_customer, delivery_route: route, scheduled_date: date,
      postponed_at: Time.current, postponement_count: 1)
    visit login_path
    fill_in "email_address", with: @admin.email_address
    fill_in "password", with: "password123"
    click_button "Ingresar"
    assert_current_path admin_planning_path
  end

  test "tablero y desgloses funcionan en computadora tablet y celular" do
    visit admin_intelligent_reports_path
    assert_current_path admin_intelligent_reports_path
    assert_text "Ventas registradas"
    assert_text "Qué necesita atención"
    assert_text "Cobranzas y cuenta corriente"
    assert_selector ".analysis-kpi", count: 4
    [ [ 1440, 1000 ], [ 1024, 900 ], [ 768, 1000 ], [ 375, 840 ] ].each do |width, height|
      page.driver.browser.manage.window.resize_to(width, height)
      assert page.evaluate_script("document.documentElement.scrollWidth <= window.innerWidth")
      page.save_screenshot(Rails.root.join("tmp/screenshots/analysis-#{width}.png"))
    end
    find(".analysis-kpi", text: "Ventas registradas").click
    assert_selector "dialog[open]", text: "Cliente del informe"
    find("button[aria-label='Cerrar detalle']").click
    within ".analysis-tabs" do
      click_link "Clientes y oportunidades"
    end
    assert_selector ".analysis-tabs a[aria-current=page]", text: "Clientes y oportunidades"
    assert_text "Las sugerencias comerciales están desactivadas para esta empresa."
    assert_text "Actividad comercial"
    within ".analysis-tabs" do
      click_link "Repartos"
    end
    assert_selector ".analysis-tabs a[aria-current=page]", text: "Repartos"
    assert_text "Movimientos de envases retornables"
    click_link "Mes", exact: true
    assert_current_path(/kind=monthly/)
    assert_selector ".analysis-segments a[aria-current=page]", text: "Mes"
    click_link "Día", exact: true
    assert_current_path(/kind=daily/)
    assert_selector ".analysis-segments a[aria-current=page]", text: "Día"
    find(".rh-cdate-trigger").click
    yesterday = Date.current - 1.day
    find("button[aria-label='Mes anterior']").click if yesterday.month != Date.current.month
    find("button.rh-dp-day[aria-label='#{yesterday.strftime('%d/%m/%Y')}']").click
    assert_current_path(/date=#{Date.current - 1.day}/)
    click_link "Hoy", exact: true
    assert_current_path(/date=#{Date.current}/)
    assert_selector ".analysis-kpi", text: "$2.000"
    assert_text "Resultado del reparto"
    page.driver.browser.manage.window.resize_to(1440, 1000)
    within ".analysis-tabs" do
      click_link "Resumen"
    end
    assert_selector ".analysis-tabs a[aria-current=page]", text: "Resumen"
    assert_text "Ventas y cobranzas"
    click_button "Modo oscuro"
    assert_selector "html[data-theme=dark]"
    page.save_screenshot(Rails.root.join("tmp/screenshots/analysis-dark.png"))
  end
end
