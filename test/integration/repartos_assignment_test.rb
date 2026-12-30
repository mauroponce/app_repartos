require "test_helper"

class RepartosAssignmentTest < ActionDispatch::IntegrationTest
  setup do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Banfield",
      latitude: -34.74, longitude: -58.39)
    @company = Company.create!(name: "Repartos", province_name: "Buenos Aires")
    @admin = @company.users.create!(name: "Administración", email_address: "repartos-admin@test.com", password: "Password123!", role: "admin")
    @first_driver = @company.users.create!(name: "Roberto", email_address: "repartos-roberto@test.com", password: "Password123!", role: "driver")
    @second_driver = @company.users.create!(name: "Federico", email_address: "repartos-federico@test.com", password: "Password123!", role: "driver")
    @customer = @company.customers.create!(name: "Cliente", street: "Maipú", street_number: "100",
      locality: locality, latitude: -34.74, longitude: -58.39, location_status: "confirmed")
    post session_path, params: { email_address: @admin.email_address, password: "Password123!" }
  end

  test "la última visita se puede reasignar y el borrador vacío se reutiliza" do
    original = @company.delivery_routes.create!(scheduled_date: Date.current, driver: @first_driver)
    destination = @company.delivery_routes.create!(scheduled_date: Date.current, driver: @second_driver)
    stop = @company.stops.create!(scheduled_date: Date.current, customer: @customer, delivery_route: original)

    return_to = admin_planning_path(date: Date.current, tab: "all", visit_status: "unassigned")
    patch assign_admin_stop_path(stop), params: { assign_target: "route:#{destination.id}", return_to: return_to }
    assert_response :see_other
    assert_redirected_to return_to
    follow_redirect!
    assert_response :success
    assert_equal destination.id, stop.reload.delivery_route_id
    assert original.reload.empty_draft_without_operations?

    get admin_planning_path(date: Date.current, selection: "route:#{original.id}")
    assert_response :success
    assert_includes response.body, "Sin ruta"
    assert_not_includes response.body, "Agregá al menos una parada"

    patch assign_admin_stop_path(stop), params: { assign_target: "driver:#{@first_driver.id}" }
    assert_response :see_other
    follow_redirect!
    assert_response :success
    assert_equal original.id, stop.reload.delivery_route_id
    assert_equal 2, @company.delivery_routes.count
    post admin_publish_all_planning_path(date: Date.current)
    assert_equal "draft", destination.reload.status
  end

  test "la parada puntual crea la ruta del repartidor recién al guardar" do
    get new_admin_stop_path(date: Date.current, driver_id: @first_driver.id)
    assert_response :success
    assert_select "select[name='assign_target'] option[selected][value='driver:#{@first_driver.id}']"
    assert_equal 0, @company.delivery_routes.count

    post admin_stops_path, params: { assign_target: "driver:#{@first_driver.id}", stop: {
      scheduled_date: Date.current, customer_id: @customer.id, time_window_mode: "any" } }
    assert_response :redirect
    assert_equal 1, @company.delivery_routes.count
    assert_equal @first_driver.id, @company.stops.last.delivery_route.driver_id
  end

  test "una parada puntual inválida no deja una ruta vacía" do
    post admin_stops_path, params: { assign_target: "driver:#{@first_driver.id}", stop: {
      scheduled_date: Date.current, customer_id: "", time_window_mode: "any" } }
    assert_response :unprocessable_entity
    assert_equal 0, @company.delivery_routes.count
  end

  test "un borrador sin visitas conserva avisos si tiene un evento operativo" do
    route = @company.delivery_routes.create!(scheduled_date: Date.current, driver: @first_driver)
    route.record_event!(kind: "created", description: "Creada")
    assert route.empty_draft_without_operations?
    route.record_event!(kind: "driver_changed", description: "Repartidor cambiado")
    assert_not route.reload.empty_draft_without_operations?

    get admin_planning_path(date: Date.current, selection: "route:#{route.id}")
    assert_response :success
    assert_includes response.body, "Agregá al menos una parada"
  end

  test "la omisión respeta el estado de ruta y permite recuperar" do
    route = @company.delivery_routes.create!(scheduled_date: Date.current, driver: @first_driver, status: "in_progress")
    stop = @company.stops.create!(scheduled_date: Date.current, customer: @customer, delivery_route: route)
    patch skip_admin_stop_path(stop)
    assert_equal "pending", stop.reload.status
    assert_equal route.id, stop.delivery_route_id

    route.update!(status: "draft")
    patch skip_admin_stop_path(stop)
    assert_equal "skipped", stop.reload.status
    assert_nil stop.delivery_route_id
    patch restore_admin_stop_path(stop)
    assert_equal "pending", stop.reload.status
  end

  test "el orden solo cambia en rutas editables" do
    route = @company.delivery_routes.create!(scheduled_date: Date.current, driver: @first_driver, status: "in_progress")
    second_customer = @company.customers.create!(name: "Segundo", street: "Mitre", locality: @customer.locality)
    first = @company.stops.create!(scheduled_date: Date.current, customer: @customer, delivery_route: route, position: 1)
    second = @company.stops.create!(scheduled_date: Date.current, customer: second_customer, delivery_route: route, position: 2)

    patch move_admin_stop_path(second, direction: "up")
    assert_equal 1, first.reload.position
    route.update!(status: "draft")
    patch move_admin_stop_path(second, direction: "up")
    assert_operator second.reload.position, :<, first.reload.position
  end
end
