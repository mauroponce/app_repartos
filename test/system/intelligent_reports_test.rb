require "application_system_test_case"

class IntelligentReportsTest < ApplicationSystemTestCase
  setup do
    Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Informe móvil")
    @company = Company.create!(name: "Agua del informe", province_name: "Buenos Aires", business_type: "water_delivery",
      water_price_20l: 1000, water_price_12l: 600)
    @admin = @company.users.create!(name: "Dueña", email_address: "report-system@test.com", password: "password123", role: "admin")
    visit login_path
    fill_in "email_address", with: @admin.email_address
    fill_in "password", with: "password123"
    click_button "Ingresar"
    assert_current_path admin_planning_path
  end

  test "informe diario y semanal legibles en tres tamaños móviles" do
    visit admin_intelligent_reports_path
    assert_current_path admin_intelligent_reports_path
    assert_text "Resumen ejecutivo"
    assert_text "Resultados comerciales"
    assert_text "Cobranzas"
    [ [ 320, 640 ], [ 375, 840 ], [ 390, 844 ] ].each do |width, height|
      page.driver.browser.manage.window.resize_to(width, height)
      assert page.evaluate_script("document.documentElement.scrollWidth <= window.innerWidth")
    end
    find("label.rh-field", text: "Período").find(".rh-cselect-trigger").click
    find(".rh-cselect-option", text: "Semanal").click
    click_button "Ver informe"
    assert_text "Recomendaciones para mañana"
  end
end
