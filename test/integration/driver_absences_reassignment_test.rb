require "test_helper"

class DriverAbsencesReassignmentTest < ActionDispatch::IntegrationTest
  setup do
    @locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Banfield")
    @company = Company.create!(name: "Agua", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 100, water_price_12l: 80)
    @admin = user("admin", "admin")
    @driver = user("original", "driver")
    @replacement = user("reemplazo", "driver")
    @customer = @company.customers.create!(name: "Cliente", street: "Mitre", locality: @locality)
    post session_path, params: { email_address: @admin.email_address, password: "password123" }
  end

  test "ausencia reasigna y registra al administrador" do
    route = make_route(@driver)
    stop = make_stop(route)
    submit_absence
    assert_redirected_to admin_driver_absences_path(@driver)
    assert_equal @replacement.id, route.reload.driver_id
    assert_equal route.id, stop.reload.delivery_route_id
    assert_equal @admin.id, route.delivery_route_events.find_by!(kind: "driver_changed").actor_id
  end

  test "ruta incompatible del reemplazo revierte ausencia y rutas anteriores" do
    earlier = make_route(@driver, Date.current)
    later = make_route(@driver, Date.current + 1)
    make_route(@replacement, Date.current + 1, "in_progress")
    submit_absence
    assert_response :unprocessable_entity
    assert_match(/ruta en curso/, response.body)
    assert_equal @driver.id, earlier.reload.driver_id
    assert_equal @driver.id, later.reload.driver_id
    assert_empty @company.driver_absences
    assert_empty earlier.delivery_route_events
  end

  test "ruta con visitas cerradas bloquea ausencia y reasignación directa" do
    route = make_route(@driver)
    stop = make_stop(route, "delivered")
    error = assert_raises(ArgumentError) { Planning::ReassignDriver.new(delivery_route: route, new_driver: @replacement).call }
    assert_match(/visitas cerradas/, error.message)
    submit_absence
    assert_response :unprocessable_entity
    assert_match(/visitas cerradas/, response.body)
    assert_equal @driver.id, route.reload.driver_id
    assert_equal route.id, stop.reload.delivery_route_id
    assert_empty @company.driver_absences
  end

  test "reasignar solo consolida rutas del reemplazo y preserva publicadas ajenas" do
    other = user("otro", "driver")
    route = make_route(@driver)
    make_stop(route)
    foreign = make_route(other, Date.current, "published")
    duplicate = make_route(other)
    original = foreign.attributes
    Planning::ReassignDriver.new(delivery_route: route, new_driver: @replacement, actor: @admin).call
    assert_equal original, foreign.reload.attributes
    assert duplicate.reload.persisted?
  end

  test "rechaza reemplazo inactivo o de otra empresa" do
    route = make_route(@driver)
    @replacement.update!(active: false)
    assert_raises(ArgumentError) { Planning::ReassignDriver.new(delivery_route: route, new_driver: @replacement).call }
    other = Company.create!(name: "Otra", province_name: "Buenos Aires")
    outsider = other.users.create!(name: "Ajeno", email_address: "#{SecureRandom.hex(6)}@test.local", role: "driver", password: "password123")
    assert_raises(ArgumentError) { Planning::ReassignDriver.new(delivery_route: route, new_driver: outsider).call }
    assert_equal @driver.id, route.reload.driver_id
  end

  test "el servicio rechaza rutas en curso y finalizadas" do
    %w[in_progress completed].each do |status|
      route = make_route(@driver, Date.current, status)
      assert_raises(ArgumentError) { Planning::ReassignDriver.new(delivery_route: route, new_driver: @replacement).call }
      assert_equal @driver.id, route.reload.driver_id
    end
  end

  test "consolidación conserva la secuencia de ambos recorridos" do
    route = make_route(@driver)
    first = make_stop(route)
    target = make_route(@replacement)
    second = make_stop(target)
    result = Planning::ReassignDriver.new(delivery_route: route, new_driver: @replacement).call
    assert_equal [ first.id, second.id ], result.stops.reload.ordered.pluck(:id)
  end

  test "la ausencia también reasigna para empresas generales" do
    company = Company.create!(name: "General", province_name: "Buenos Aires")
    admin = company.users.create!(name: "Admin", email_address: "#{SecureRandom.hex(6)}@test.local", role: "admin", password: "password123")
    driver = company.users.create!(name: "Chofer", email_address: "#{SecureRandom.hex(6)}@test.local", role: "driver", password: "password123")
    replacement = company.users.create!(name: "Reemplazo", email_address: "#{SecureRandom.hex(6)}@test.local", role: "driver", password: "password123")
    route = company.delivery_routes.create!(scheduled_date: Date.current, driver: driver)
    delete session_path
    post session_path, params: { email_address: admin.email_address, password: "password123" }
    post admin_driver_absences_path(driver), params: { driver_absence: { starts_on: Date.current, ends_on: Date.current, replacement_driver_id: replacement.id, reason: "sick" }, reassign_existing_routes: "1" }
    assert_redirected_to admin_driver_absences_path(driver)
    assert_equal replacement.id, route.reload.driver_id
    assert_equal admin.id, route.delivery_route_events.find_by!(kind: "driver_changed").actor_id
  end

  private

  def user(name, role)
    @company.users.create!(name: name, email_address: "#{name}-#{SecureRandom.hex(5)}@test.local", role: role, password: "password123")
  end

  def make_route(driver, date = Date.current, status = "draft")
    @company.delivery_routes.create!(scheduled_date: date, driver: driver, status: status)
  end

  def make_stop(route, status = "pending")
    @company.stops.create!(customer: @customer, delivery_route: route, scheduled_date: route.scheduled_date, status: status)
  end

  def submit_absence
    post admin_driver_absences_path(@driver), params: { driver_absence: { starts_on: Date.current, ends_on: Date.current + 1, replacement_driver_id: @replacement.id, reason: "sick" }, reassign_existing_routes: "1" }
  end
end
