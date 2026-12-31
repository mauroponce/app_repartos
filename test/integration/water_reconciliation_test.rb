require "test_helper"

class WaterReconciliationTest < ActionDispatch::IntegrationTest
  setup do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Rendición Test")
    @company = Company.create!(name: "Rendición Test", province_name: "Buenos Aires",
      water_enabled: true, water_price_20l: 4500, water_price_12l: 3000)
    @admin = @company.users.create!(name: "Admin", email_address: "water-recon-admin@test.com", password: "Password123!", role: "admin")
    @driver = @company.users.create!(name: "Chofer", email_address: "water-recon-driver@test.com", password: "Password123!", role: "driver")
    customer = @company.customers.create!(name: "Cliente", street: "Mitre", locality: locality,
      latitude: -34.71, longitude: -58.25, location_status: "confirmed")
    @route = @company.delivery_routes.create!(scheduled_date: Date.new(2026, 12, 22), driver: @driver, status: "published")
    @cash_stop = @company.stops.create!(scheduled_date: @route.scheduled_date, customer:, delivery_route: @route,
      water_planned_20l: 1, water_unit_price_20l: 4500, amount_to_collect: 4500)
    @transfer_stop = @company.stops.create!(scheduled_date: @route.scheduled_date, customer:, delivery_route: @route,
      water_planned_20l: 1, water_unit_price_20l: 4500, amount_to_collect: 4500)
    post session_path, params: { email_address: @admin.email_address, password: "Password123!" }
  end

  test "reconciliation waits for closures, counts only cash and preserves original after correction" do
    post confirm_reconciliation_admin_delivery_route_path(@route), params: { counted_cash: 0 }
    assert_nil @route.reload.route_reconciliation

    close(@cash_stop, amount: 4500, method: "cash")
    close(@transfer_stop, amount: 4500, method: "transfer")
    get reconciliation_admin_delivery_route_path(@route)
    assert_response :success
    assert_select "body", text: /Efectivo esperado:.*4.500/m

    post confirm_reconciliation_admin_delivery_route_path(@route), params: { counted_cash: 4000 }
    assert_nil @route.reload.route_reconciliation
    post confirm_reconciliation_admin_delivery_route_path(@route), params: { counted_cash: 4500 }
    reconciliation = @route.reload.route_reconciliation
    assert_equal 4500, reconciliation.expected_cash.to_i
    assert_equal 9000, reconciliation.collected_total.to_i
    assert_equal 0, reconciliation.difference.to_i

    @transfer_stop.reload.update!(payment_method: "check")
    assert reconciliation.needs_review?
    @transfer_stop.update!(payment_method: "transfer")
    assert_not reconciliation.needs_review?
    @cash_stop.reload.update!(collected_amount: 4000)
    assert reconciliation.needs_review?

    get export_admin_deliveries_path(from: @route.scheduled_date, to: @route.scheduled_date,
      delivery_route_id: @route.id, view: "visits")
    assert_response :success
    assert_includes response.body, "Cobrado en visita"
  end

  test "planning map, both tracking views and driver snapshot show planned water" do
    get admin_planning_path(date: @route.scheduled_date, tab: "driver", route_id: @route.id)
    assert_response :success
    assert_select "body", text: /Agua: 1 × 20 L/
    assert_includes response.body, "-34.71"

    get admin_tracking_path(date: @route.scheduled_date, view: "table")
    assert_response :see_other
    follow_redirect!
    assert_response :success
    assert_select "body", text: /Agua: 1 × 20 L/
    get admin_tracking_path(date: @route.scheduled_date, view: "map", map_tab: "driver", driver_id: @driver.id)
    assert_redirected_to admin_planning_path(date: @route.scheduled_date, driver_id: @driver.id)
    follow_redirect!
    assert_response :success
    assert_select "body", text: /Agua: 1 × 20 L/m

    delete session_path
    post session_path, params: { email_address: @driver.email_address, password: "Password123!" }
    get driver_today_path(date: @route.scheduled_date), as: :json
    assert_response :success
    assert response.parsed_body["water_enabled"]
    assert_equal 1, response.parsed_body["routes"].first["stops"].first["water_planned_20l"]
  end

  test "disabling water after completed visits keeps historical views and correction available" do
    close(@cash_stop, amount: 4500, method: "cash")
    close(@transfer_stop, amount: 4500, method: "transfer")
    @company.update!(water_enabled: false)

    get admin_tracking_path(date: @route.scheduled_date, view: "table")
    assert_response :see_other
    follow_redirect!
    assert_response :success
    assert_select "body", text: /Llenos 1 \/ 0/
    get admin_tracking_path(date: @route.scheduled_date, view: "map", map_tab: "driver", driver_id: @driver.id)
    assert_redirected_to admin_planning_path(date: @route.scheduled_date, driver_id: @driver.id)
    follow_redirect!
    assert_response :success
    assert_select "body", text: /Llenos 1 \/ 0/
    get correction_admin_stop_path(@cash_stop)
    assert_response :success
    assert_select "input[name='water_delivered_20l']"

    delete session_path
    post session_path, params: { email_address: @driver.email_address, password: "Password123!" }
    get driver_today_path(date: @route.scheduled_date), as: :json
    assert_response :success
    assert_equal false, response.parsed_body["water_enabled"]
    assert_equal 1, response.parsed_body["routes"].first["stops"].first["water_delivered_20l"]
  end

  test "manual customer creation ignores legacy container balance parameters" do
    post admin_customers_path, params: {
      work_mode: "one_off", water_initial_20l: 3, water_initial_12l: 2,
      customer: { name: "Cliente nuevo", street: "Belgrano", locality_id: @cash_stop.customer.locality_id,
        water_usual_20l: 5, water_usual_12l: 1 }
    }
    assert_response :redirect
    customer = @company.customers.find_by!(name: "Cliente nuevo")
    assert_equal [ 0, 0 ], [ customer.water_balance_20l, customer.water_balance_12l ]
    assert_empty customer.water_container_movements
  end

  private

  def close(stop, amount:, method:)
    result = DriverSync::ProcessOperation.new(user: @driver, params: { operation_id: SecureRandom.uuid,
      action: "close_stop", payload: { stop_id: stop.id, status: "delivered",
        water_delivered_20l: 1, collected_amount: amount, payment_method: method } }).call
    assert_equal "applied", result.operation.status, result.operation.error_message
  end
end
