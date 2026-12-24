require "test_helper"

class PlanningAndRoutesTest < ActionDispatch::IntegrationTest
  setup do
    @locality = Locality.create!(
      georef_id: "06427010000",
      province_code: "AR-B",
      province_name: "Buenos Aires",
      department_name: "Lomas de Zamora",
      name: "Banfield"
    )
    @company = Company.create!(
      name: "Distribuidora Norte",
      province_name: "Buenos Aires",
      use_vehicles: true,
      default_departure_time: "08:00"
    )
    @admin = @company.users.create!(
      name: "Admin Test",
      email_address: "admin-planning-#{SecureRandom.hex(4)}@example.com",
      password: "password123",
      password_confirmation: "password123",
      role: "admin",
      active: true
    )
    @vehicle = @company.vehicles.create!(
      name: "Kangoo 1",
      vehicle_type: "van",
      status: "active"
    )
    @driver = @company.users.create!(
      name: "Camila Reparto",
      email_address: "camila-#{SecureRandom.hex(4)}@example.com",
      password: "password123",
      password_confirmation: "password123",
      role: "driver",
      active: true,
      color: User::DRIVER_COLORS.first,
      usual_vehicle: @vehicle
    )
    @customer = @company.customers.create!(
      name: "Kiosco Centro",
      street: "Av. Rivadavia",
      street_number: "1234",
      locality: @locality,
      location_status: "confirmed",
      latitude: -34.6037,
      longitude: -58.3816
    )

    post session_path, params: { email_address: @admin.email_address, password: "password123" }
    follow_redirect!
  end

  test "permite reasignar repartidor y vehículo desde planificación" do
    route = @company.delivery_routes.create!(scheduled_date: Date.current, driver: @driver, vehicle: @vehicle, status: "draft")
    replacement = @company.users.create!(name: "Reemplazo", email_address: "replacement-#{SecureRandom.hex(4)}@example.com", password: "password123", role: "driver", active: true)
    vehicle = @company.vehicles.create!(name: "Vehículo reemplazo", vehicle_type: "van", status: "active")
    get admin_planning_path(date: Date.current, tab: "driver", route_id: route.id)
    assert_select "form[action='#{admin_delivery_route_path(route)}']" do
      assert_select "select[name='delivery_route[driver_id]']"
      assert_select "select[name='delivery_route[vehicle_id]']"
      assert_select "input[type=submit][value='Guardar asignación']"
    end
    patch admin_delivery_route_path(route), params: { delivery_route: { driver_id: replacement.id, vehicle_id: vehicle.id } }
    assert_equal replacement.id, route.reload.driver_id
    assert_equal vehicle.id, route.vehicle_id
  end

  test "publicar identifica ubicaciones pendientes y permite volver a la ruta" do
    @customer.update!(location_status: "needs_review")
    route = @company.delivery_routes.create!(scheduled_date: Date.current, driver: @driver, vehicle: @vehicle, status: "draft")
    @company.stops.create!(scheduled_date: Date.current, customer: @customer, delivery_route: route, status: "pending")

    post publish_admin_delivery_route_path(route)
    assert_equal "draft", route.reload.status
    follow_redirect!
    assert_select "section[aria-label='Ubicaciones pendientes de publicación']", text: /Kiosco Centro.*ubicación sin confirmar/m
    assert_select "a[href=?]", edit_admin_customer_path(@customer, planning_route_id: route.id)
    patch admin_customer_path(@customer), params: { planning_route_id: route.id, confirm_location: "1", customer: { latitude: -34.6037, longitude: -58.3816 } }
    assert_redirected_to admin_planning_path(date: route.scheduled_date, route_id: route.id)
    assert_equal "confirmed", @customer.reload.location_status
    assert_equal @driver.id, route.reload.driver_id
  end

  test "publicar las rutas listas deja bloqueadas las que necesitan corrección" do
    other_driver = @company.users.create!(name: "Otra repartidora", email_address: "other-#{SecureRandom.hex(5)}@example.test", password: "password123", role: "driver", active: true)
    other_vehicle = @company.vehicles.create!(name: "Otro vehículo", vehicle_type: "van", status: "active")
    pending_customer = @company.customers.create!(name: "Pendiente", street: "Mitre", locality: @locality, location_status: "unlocated")
    ready = @company.delivery_routes.create!(scheduled_date: Date.current, driver: @driver, vehicle: @vehicle, status: "draft")
    blocked = @company.delivery_routes.create!(scheduled_date: Date.current, driver: other_driver, vehicle: other_vehicle, status: "draft")
    @company.stops.create!(scheduled_date: Date.current, customer: @customer, delivery_route: ready, status: "pending")
    @company.stops.create!(scheduled_date: Date.current, customer: pending_customer, delivery_route: blocked, status: "pending")
    get admin_planning_path(date: Date.current)
    assert_select "button", text: /Publicar rutas \(1\)/
    assert_select "section[aria-label='Rutas bloqueadas']", text: /Otra repartidora.*Revisá ubicaciones sin confirmar/m
    post admin_publish_all_planning_path(date: Date.current)
    assert_equal "published", ready.reload.status
    assert_equal "draft", blocked.reload.status
  end

  test "vehículo compartido bloquea la publicación conjunta de rutas válidas" do
    other_driver = @company.users.create!(name: "Otra repartidora", email_address: "conflict-#{SecureRandom.hex(5)}@example.test", password: "password123", role: "driver", active: true)
    routes = [ @driver, other_driver ].map do |driver|
      route = @company.delivery_routes.create!(scheduled_date: Date.current, driver: driver, vehicle: @vehicle, status: "draft")
      @company.stops.create!(scheduled_date: Date.current, customer: @customer, delivery_route: route, status: "pending")
      route
    end
    get admin_planning_path(date: Date.current)
    assert_select "button", text: /Publicar rutas/, count: 0
    assert_select "section[aria-label='Rutas bloqueadas']", text: /vehículo está asignado a otra ruta/
    post admin_publish_all_planning_path(date: Date.current)
    assert routes.all? { |route| route.reload.status == "draft" }
  end

  test "consultar una jornada no modifica rutas de otras fechas ni jornadas históricas" do
    @driver.update!(active: false)
    yesterday = Date.current - 1
    route = @company.delivery_routes.create!(scheduled_date: yesterday, driver: @driver, status: "published")
    stop = @company.stops.create!(scheduled_date: yesterday, customer: @customer, delivery_route: route, status: "pending")

    get admin_planning_path(date: Date.current)
    assert_response :success
    assert_equal "published", route.reload.status
    assert_equal route.id, stop.reload.delivery_route_id

    get admin_planning_path(date: yesterday)
    assert_response :success
    assert_equal "published", route.reload.status
    assert_equal @driver.id, route.driver_id
    assert_equal route.id, stop.reload.delivery_route_id
  end

  test "planning view cancels a route assigned to an inactive driver" do
    inactive_driver = @company.users.create!(
      name: "Repartidor Inactivo",
      email_address: "inactivo-#{SecureRandom.hex(4)}@example.com",
      password: "password123",
      password_confirmation: "password123",
      role: "driver",
      active: false,
      color: User::DRIVER_COLORS.second
    )
    maintenance_vehicle = @company.vehicles.create!(
      name: "Fiorino Taller",
      vehicle_type: "van",
      status: "maintenance"
    )
    route = @company.delivery_routes.create!(
      scheduled_date: Date.current,
      driver: inactive_driver,
      vehicle: maintenance_vehicle,
      status: "draft"
    )

    get admin_planning_path(date: Date.current, route_id: route.id)
    assert_response :success
    assert_select "section.rh-stage[data-controller='map']"
    assert_equal "cancelled", route.reload.status
    assert_nil route.driver_id
    assert_select "select[name='selection'] option", text: "Camila Reparto"
    assert_select "select[name='selection'] option", text: "Repartidor Inactivo", count: 0
  end

  test "planning view disables route editing controls when route is in_progress" do
    route = @company.delivery_routes.create!(
      scheduled_date: Date.current,
      driver: @driver,
      vehicle: @vehicle,
      status: "in_progress"
    )
    @company.stops.create!(
      delivery_route: route,
      customer: @customer,
      scheduled_date: Date.current,
      position: 1,
      status: "pending"
    )

    get admin_planning_path(date: Date.current, route_id: route.id)
    assert_response :success
    assert_select "select[name='delivery_route[driver_id]'][disabled]"
    assert_select "button[disabled]", text: /Optimizar orden/
    assert_select "button[disabled]", text: /Publicar/
  end

  test "planning permite asignar otro vehículo a una ruta borrador" do
    other_vehicle = @company.vehicles.create!(name: "Fiorino 2", vehicle_type: "van")
    route = @company.delivery_routes.create!(scheduled_date: Date.current, driver: @driver,
      vehicle: @vehicle, status: "draft")

    get admin_planning_path(date: Date.current, route_id: route.id)
    assert_response :success
    assert_select "select[name='delivery_route[vehicle_id]'] option[value='#{other_vehicle.id}']"

    patch admin_delivery_route_path(route), params: { delivery_route: { vehicle_id: other_vehicle.id } }
    assert_redirected_to admin_planning_path(date: route.scheduled_date, route_id: route.id)
    assert_equal other_vehicle.id, route.reload.vehicle_id
    assert route.delivery_route_events.where(kind: "vehicle_changed").exists?
  end

  test "delivery routes controller blocks mutations on non-editable routes" do
    route = @company.delivery_routes.create!(
      scheduled_date: Date.current,
      driver: @driver,
      status: "in_progress"
    )

    patch admin_delivery_route_path(route), params: { delivery_route: { departure_time: "09:00" } }
    assert_redirected_to admin_planning_path(date: route.scheduled_date, route_id: route.id)
    assert_match "no se puede modificar", flash[:alert]

    post optimize_admin_delivery_route_path(route)
    assert_redirected_to admin_planning_path(date: route.scheduled_date, route_id: route.id)
    assert_match "no se puede modificar", flash[:alert]

    post publish_admin_delivery_route_path(route)
    assert_redirected_to admin_planning_path(date: route.scheduled_date, route_id: route.id)
    assert_match "no se puede modificar", flash[:alert]

    patch reassign_admin_delivery_route_path(route), params: { driver_id: @driver.id }
    assert_redirected_to admin_planning_path(date: route.scheduled_date, route_id: route.id)
    assert_match "no se puede modificar", flash[:alert]

    assert_no_difference "DeliveryRoute.count" do
      delete admin_delivery_route_path(route)
    end
    assert_redirected_to admin_planning_path(date: route.scheduled_date, route_id: route.id)
  end

  test "destroy prevents deleting a route with closed stops and allows deleting draft route with open stops" do
    route_with_closed = @company.delivery_routes.create!(
      scheduled_date: Date.current,
      driver: @driver,
      status: "published"
    )
    @company.stops.create!(
      delivery_route: route_with_closed,
      customer: @customer,
      scheduled_date: Date.current,
      position: 1,
      status: "delivered"
    )

    assert_no_difference "DeliveryRoute.count" do
      delete admin_delivery_route_path(route_with_closed)
    end
    assert_redirected_to admin_planning_path(date: route_with_closed.scheduled_date, route_id: route_with_closed.id)
    assert_match "paradas cerradas", flash[:alert]

    open_route = @company.delivery_routes.create!(
      scheduled_date: Date.current + 1.day,
      driver: @driver,
      status: "draft"
    )
    open_stop = @company.stops.create!(
      delivery_route: open_route,
      customer: @customer,
      scheduled_date: Date.current + 1.day,
      position: 1,
      status: "pending"
    )

    assert_difference "DeliveryRoute.count", -1 do
      delete admin_delivery_route_path(open_route)
    end
    assert_nil open_stop.reload.delivery_route_id
  end

  test "reassign driver only assigns usual_vehicle when company uses vehicles" do
    route = @company.delivery_routes.create!(scheduled_date: Date.current, status: "draft")

    @company.update!(use_vehicles: false)
    Planning::ReassignDriver.new(delivery_route: route, new_driver: @driver).call
    assert_equal @driver, route.reload.driver
    assert_nil route.vehicle

    @company.update!(use_vehicles: true)
    Planning::ReassignDriver.new(delivery_route: route, new_driver: @driver).call
    assert_equal @vehicle, route.reload.vehicle
  end

  test "driver drawer renders work_schedule inputs and keeps 422 errors inside drawer turbo frame" do
    get new_admin_driver_path, headers: { "Turbo-Frame" => "drawer" }
    assert_response :success
    assert_select "form[data-turbo-frame='_top']", count: 0
    (1..7).each do |day|
      assert_select "input[name='work_schedule[#{day}][enabled]']"
      assert_select "input[name='work_schedule[#{day}][start]']"
      assert_select "input[name='work_schedule[#{day}][end]']"
    end

    post admin_drivers_path,
      params: {
        user: { name: "", email_address: "" },
        work_schedule: { "1" => { enabled: "1", start: "07:30", end: "16:30" } }
      },
      headers: { "Turbo-Frame" => "drawer" }
    assert_response :unprocessable_entity
    assert_select "turbo-frame#drawer"
    assert_not_includes response.body, "<html"
  end

  test "driver create saves work_schedule params" do
    assert_difference "User.where(role: 'driver').count", 1 do
      post admin_drivers_path, params: {
        user: {
          name: "Nuevo Repartidor",
          email_address: "nuevo-#{SecureRandom.hex(4)}@example.com",
          password: "password123",
          active: "1"
        },
        work_schedule: {
          "1" => { enabled: "1", start: "07:00", end: "15:00" },
          "6" => { enabled: "0", start: "08:00", end: "12:00" }
        }
      }
    end

    created = @company.drivers.order(:id).last
    assert_equal true, created.work_schedule.dig("1", "enabled")
    assert_equal "07:00", created.work_schedule.dig("1", "start")
    assert_equal false, created.work_schedule.dig("6", "enabled")
  end
end
