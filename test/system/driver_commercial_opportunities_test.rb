require "application_system_test_case"

class DriverCommercialOpportunitiesTest < ApplicationSystemTestCase
  setup do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Comercial móvil")
    @company = Company.create!(name: "Agua comercial móvil", province_name: "Buenos Aires", business_type: "water_delivery",
      water_price_20l: 1000, water_price_12l: 600, driver_orders_enabled: true,
      commercial_suggestions_enabled: true)
    @driver = @company.users.create!(name: "Repartidor", email_address: "commercial-mobile@test.com", password: "password123", role: "driver")
    @customer = @company.customers.create!(name: "Cliente comercial", street: "Mitre", locality: locality,
      water_account_opening_known: true)
    @route = @company.delivery_routes.create!(driver: @driver, status: "published", scheduled_date: Date.current)
    [ 49, 42, 35, 28, 21, 14 ].each do |days|
      @company.stops.create!(customer: @customer, scheduled_date: Date.current - days, status: "delivered",
        water_planned_20l: 2, water_delivered_20l: 2,
        water_unit_price_20l: 1000, water_unit_price_12l: 600, completed_at: days.days.ago)
    end
    CommercialOpportunities::Refresh.new(company: @company).call
    @item = @company.commercial_opportunities.find_by!(kind: "replenishment")
    @stop = @company.stops.create!(customer: @customer, delivery_route: @route, scheduled_date: Date.current,
      water_unit_price_20l: 1000, water_unit_price_12l: 600)
    page.driver.browser.manage.window.resize_to(375, 840)
    visit login_path
    fill_in "email_address", with: @driver.email_address
    fill_in "password", with: "password123"
    click_button "Ingresar"
  end

  test "muestra señal discreta en lista y detalle, y sincroniza descarte offline" do
    assert_text "Hace 14 días que no compra", wait: 20
    find(".driver-stop[data-stop-id='#{@stop.id}']").click
    within "[data-driver-detail-backdrop]:not([hidden])" do
      assert_text "Oportunidad"
      assert_button "Programar pedido"
    end
    [ [ 320, 640 ], [ 390, 844 ] ].each do |width, height|
      page.driver.browser.manage.window.resize_to(width, height)
      assert_operator page.evaluate_script("document.documentElement.scrollWidth"), :<=, page.evaluate_script("window.innerWidth")
    end
    browser = page.driver.browser
    browser.execute_cdp("Network.enable")
    browser.execute_cdp("Network.emulateNetworkConditions", offline: true, latency: 0, downloadThroughput: 0, uploadThroughput: 0)
    page.refresh
    assert_text "Hace 14 días que no compra", wait: 20
    find(".driver-stop[data-stop-id='#{@stop.id}']").click
    within "[data-driver-detail-backdrop]:not([hidden])" do
      click_button "Descartar"
      assert_no_text "Oportunidad"
    end
    assert_equal "pending", @item.reload.status
    browser.execute_cdp("Network.emulateNetworkConditions", offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: -1)
    page.execute_script("window.dispatchEvent(new Event('online'))")
    assert_text "Al día", wait: 20
    assert_equal "dismissed", @item.reload.status
  ensure
    browser&.execute_cdp("Network.emulateNetworkConditions", offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: -1)
  end
end
