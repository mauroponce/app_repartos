require "test_helper"

class AccessAndPlanningFlowTest < ActionDispatch::IntegrationTest
  setup do
    @loc = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Lomas de Zamora", latitude: -34.7609, longitude: -58.4063)
    @super_admin = User.create!(name: "Super", email_address: "super@rutahoy.test", password: "password123", role: "super_admin")

    @company_a = Company.create!(name: "Empresa A", province_name: "Buenos Aires", depot_latitude: -34.76, depot_longitude: -58.40)
    @admin_a = @company_a.users.create!(name: "Admin A", email_address: "admin_a@rutahoy.test", password: "password123", role: "admin")
    @driver_a = @company_a.users.create!(name: "Chofer A", email_address: "driver_a@rutahoy.test", password: "password123", role: "driver")

    @company_b = Company.create!(name: "Empresa B", province_name: "Buenos Aires")
    @customer_b = @company_b.customers.create!(name: "Cliente Secreto B", street: "Laprida", locality: @loc)
  end

  test "there is no public signup route and PWA manifest/SW respond" do
    get "/signup"
    assert_response :not_found

    get pwa_manifest_path
    assert_response :success
    assert_includes response.body, "RutaHoy Repartidores"

    get pwa_service_worker_path
    assert_response :success
    assert_includes response.body, "rutahoy-pwa"
  end

  test "super_admin can create a new company and initial admin" do
    sign_in_as(@super_admin)
    assert_redirected_to super_admin_companies_path

    assert_difference -> { Company.count } => 1, -> { User.where(role: "admin").count } => 1 do
      post super_admin_companies_path, params: {
        company: { name: "Distribuidora Nueva", province_name: "Buenos Aires", depot_street: "Laprida", depot_locality_id: @loc.id },
        admin: { name: "Owner", email_address: "owner@nueva.test" }
      }
    end
    assert_redirected_to super_admin_companies_path
  end

  test "tenant isolation prevents admin A from accessing company B customer" do
    sign_in_as(@admin_a)
    get edit_admin_customer_path(@customer_b)
    assert_response :not_found
  end

  test "end-to-end planning, publish, and driver PWA offline sync" do
    sign_in_as(@admin_a)
    post admin_customers_path, params: {
      customer: {
        name: "Mercado Sur",
        street: "Av. Meeks",
        street_number: "500",
        locality_id: @loc.id,
        latitude: -34.7701,
        longitude: -58.4002,
        location_manually_confirmed: "1",
        usual_driver_id: @driver_a.id
      },
      schedule_weekdays: [ Date.current.cwday.to_s ],
      schedule_interval_weeks: "1",
      schedule_starts_on: Date.current.iso8601
    }
    assert_redirected_to admin_customers_path

    # Planificar y auto-armar rutas del día
    post admin_auto_plan_path(date: Date.current.iso8601)
    assert_response :redirect
    route = @company_a.delivery_routes.for_date(Date.current).last
    assert_not_nil route
    assert_equal @driver_a.id, route.driver_id

    # Publicar ruta
    post publish_admin_delivery_route_path(route)
    assert_equal "published", route.reload.status

    # Repartidor inicia sesión, descarga su JSON y cierra la parada
    delete session_path
    sign_in_as(@driver_a)

    get driver_today_path(format: :json)
    assert_response :success
    json = JSON.parse(response.body)
    assert_equal 1, json["routes"].size
    stop_id = json["routes"].first["stops"].first["id"]

    post driver_sync_operations_path, params: {
      operation_id: SecureRandom.uuid,
      action_type: "close_stop",
      client_recorded_at: Time.current.iso8601,
      payload: { stop_id: stop_id, status: "delivered", collected_amount: 15000, payment_method: "cash" }
    }, as: :json
    assert_response :success
    assert_equal "delivered", Stop.find(stop_id).status
    assert_equal "completed", route.reload.status
  end

  test "recurring page renders weekly and biweekly customer schedules and uses Spanish routes" do
    assert_equal "/ingresar", login_path
    assert_equal "/admin/planificar", admin_planning_path
    assert_equal "/admin/recurrentes", admin_recurring_path
    assert_equal "/admin/seguimiento", admin_tracking_path
    assert_equal "/admin/historial", admin_history_path
    assert_equal "/admin/clientes", admin_customers_path
    assert_equal "/repartidor/hoy", driver_today_path

    customer = @company_a.customers.create!(name: "Panadería Central", street: "Meeks", street_number: "120", locality: @loc)
    customer.customer_schedules.create!(company: @company_a, weekday: 1, interval_weeks: 1)
    customer.customer_schedules.create!(company: @company_a, weekday: 4, interval_weeks: 2)

    sign_in_as(@admin_a)
    get admin_recurring_path
    assert_response :success
    assert_includes response.body, "Panadería Central"
    assert_includes response.body, "Semanal"
    assert_includes response.body, "Quincenal"
    assert_select "header.moduleLine nav.modTabs" do
      assert_select "a.modTab.is-active[href='#{admin_planning_path}'] svg use[href='#ic-Route']"
      assert_select "a.modTab[href='#{admin_tracking_path}'] svg use[href='#ic-MapPin']"
      assert_select "a.modTab[href='#{admin_customers_path}'] svg use[href='#ic-Truck']"
      assert_select "button.modTab.is-disabled[disabled]", text: /Analizar\s+Próximamente/
    end
  end

  test "tracking and history pages render active routes using scheduled_date and vehicle display_name" do
    vehicle = @company_a.vehicles.create!(name: "Kangoo", license_plate: "AB123CD", vehicle_type: "van")
    customer = @company_a.customers.create!(name: "Almacén Sur", street: "Laprida", street_number: "300", locality: @loc)

    today_route = @company_a.delivery_routes.create!(scheduled_date: Date.current, driver: @driver_a, vehicle: vehicle, status: "published")
    @company_a.stops.create!(scheduled_date: Date.current, delivery_route: today_route, customer: customer, status: "delivered")

    past_route = @company_a.delivery_routes.create!(scheduled_date: Date.current - 1.day, driver: @driver_a, vehicle: vehicle, status: "completed")
    @company_a.stops.create!(scheduled_date: Date.current - 1.day, delivery_route: past_route, customer: customer, status: "delivered")

    sign_in_as(@admin_a)

    get admin_tracking_path
    assert_response :success
    assert_includes response.body, "Chofer A"
    assert_includes response.body, "Kangoo · AB123CD"
    assert_includes response.body, "1/1 entregadas"

    get admin_history_path
    assert_response :success
    assert_includes response.body, "Chofer A"
    assert_includes response.body, "Kangoo · AB123CD"
  end

  private

  def sign_in_as(user)
    post session_path, params: { email_address: user.email_address, password: "password123" }
  end
end
