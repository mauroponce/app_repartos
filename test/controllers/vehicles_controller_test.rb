require "test_helper"

class VehiclesControllerTest < ActionDispatch::IntegrationTest
  setup { @company = companies(:one) }

  test "manager can create and edit a vehicle without inventing capacity" do
    sign_in_as users(:one)
    assert_difference -> { @company.vehicles.count }, 1 do
      post vehicles_path, params: { vehicle: { name: "Camioneta 1", license_plate: "aa 123 bb", kind: "van", status: "active", usual_driver_id: users(:driver).id } }
    end
    vehicle = @company.vehicles.last
    assert_equal "AA 123 BB", vehicle.license_plate
    assert_nil vehicle.capacity_quantity
    assert_equal users(:driver), vehicle.usual_driver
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

  test "historical usual driver remains visible when that driver becomes inactive" do
    driver = @company.users.create!(name: "Histórico", email_address: "historico-#{SecureRandom.hex(4)}@test.local",
      role: :driver, password: "Password-2026")
    vehicle = @company.vehicles.create!(name: "Unidad histórica", usual_driver: driver)
    driver.update!(status: :inactive)
    sign_in_as users(:one)
    get edit_vehicle_path(vehicle)
    assert_response :success
    assert_select "select[name='vehicle[usual_driver_id]'] option[selected][value='#{driver.id}']", text: /Histórico \(inactivo\)/
    patch vehicle_path(vehicle), params: { vehicle: { name: "Unidad histórica", kind: vehicle.kind, status: vehicle.status,
      usual_driver_id: driver.id } }
    assert_response :see_other
    assert_equal driver.id, vehicle.reload.usual_driver_id
  end
end
