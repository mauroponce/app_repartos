require "test_helper"

class VehiclesControllerTest < ActionDispatch::IntegrationTest
  setup { @company = companies(:one) }

  test "manager can create and edit a vehicle without inventing capacity" do
    sign_in_as users(:one)
    assert_difference -> { @company.vehicles.count }, 1 do
      post vehicles_path, params: { vehicle: { name: "Camioneta 1", license_plate: "aa 123 bb", kind: "van", status: "active", usual_driver_ids: [ users(:driver).id ] } }
    end
    vehicle = @company.vehicles.last
    assert_equal "AA 123 BB", vehicle.license_plate
    assert_nil vehicle.capacity_quantity
    assert_equal vehicle, users(:driver).reload.usual_vehicle
    assert_redirected_to vehicles_path
    patch vehicle_path(vehicle), params: { vehicle: { name: "Camioneta 1", kind: "van", status: "inactive", capacity_quantity: "900", capacity_unit: "kg" } }
    assert_redirected_to vehicles_path
    assert_equal "kg", vehicle.reload.capacity_unit
    assert vehicle.inactive?
  end

  test "vehicles are isolated by company and denied to drivers" do
    vehicle = @company.vehicles.create!(name: "Unidad privada")
    sign_in_as users(:two)
    get edit_vehicle_path(vehicle)
    assert_response :not_found
    patch vehicle_path(vehicle), params: { vehicle: { name: "Cambiado" } }
    assert_response :not_found
    sign_in_as users(:driver)
    get vehicles_path
    assert_response :forbidden
    post vehicles_path, params: { vehicle: { name: "No autorizado" } }
    assert_response :forbidden
  end

  test "plates normalize separators within the tenant and missing plates remain optional" do
    sign_in_as users(:one)
    2.times do |index|
      post vehicles_path, params: { vehicle: { name: "Sin patente #{index}", kind: "van", status: "active" } }
      assert_response :see_other
    end
    post vehicles_path, params: { vehicle: { name: "Primero", license_plate: "AE 123 AB", kind: "van", status: "active" } }
    assert_response :see_other
    assert_no_difference -> { @company.vehicles.count } do
      post vehicles_path, params: { vehicle: { name: "Duplicado", license_plate: "ae-123-ab", kind: "van", status: "active" } }
    end
    assert_response :unprocessable_entity
    assert_select ".bad[role=alert]", text: /patente/i
  end

  test "several drivers can prefer a vehicle and inactive preferences remain visible" do
    driver = @company.users.create!(name: "Histórico", email_address: "historico-#{SecureRandom.hex(4)}@test.local",
      role: :driver, password: "Password-2026")
    vehicle = @company.vehicles.create!(name: "Unidad histórica")
    driver.update!(usual_vehicle: vehicle)
    driver.update!(status: :inactive)
    sign_in_as users(:one)
    get edit_vehicle_path(vehicle)
    assert_response :success
    assert_equal vehicle, driver.reload.usual_vehicle
    patch vehicle_path(vehicle), params: { vehicle: { name: "Unidad histórica", kind: vehicle.kind, status: vehicle.status,
      usual_driver_ids: [ driver.id, users(:driver).id ] } }
    assert_response :see_other
    assert_equal [ driver.id, users(:driver).id ].sort, vehicle.reload.usual_drivers.pluck(:id).sort
  end

  test "approved Kangoo example opens planning with all twelve visits and does not save a route" do
    company = DemoV2Seeds.install!
    administrator = company.users.find_by!(email_address: DemoV2Seeds::ADMIN_EMAIL)
    sign_in_as administrator
    travel_to Time.find_zone!(company.time_zone).parse("2026-12-14 09:00") do
      get vehicles_path(date: DemoV2Seeds::DATE)
      assert_response :success
      assert_select "a[href=?]", daily_planning_path(date: DemoV2Seeds::DATE, sample: "kangoo"), text: /Probar con la Kangoo/
      assert_equal 0, company.delivery_runs.count
      get daily_planning_path(date: DemoV2Seeds::DATE, sample: "kangoo")
      assert_response :success
      assert_equal 12, company.delivery_orders.where(scheduled_date: DemoV2Seeds::DATE).count
      assert_equal 0, company.delivery_runs.count
      assert_select "[data-initial-driver=?]", company.users.driver.find_by!(name: "Camila Acosta").id.to_s
      assert_select "[data-initial-ids]" do |nodes|
        assert_equal 12, JSON.parse(nodes.first["data-initial-ids"]).size
      end
    end
  end
end
