require "test_helper"

class ReturnableContainerManagementTest < ActionDispatch::IntegrationTest
  setup do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Envases UI")
    @company = Company.create!(name: "Agua", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 1000, water_price_12l: 800)
    @admin = @company.users.create!(name: "Admin", email_address: "containers-admin@test.com", password: "password123", role: "admin")
    @customer = @company.customers.create!(name: "Ana", street: "Mitre", locality: locality)
    @type = @company.returnable_container_types.create!(name: "Sifón")
    post session_path, params: { email_address: @admin.email_address, password: "password123" }
  end

  test "administrator can confirm, adjust and filter a dynamic container without changing account" do
    get water_balance_admin_customer_path(@customer)
    assert_response :success
    assert_includes response.body, "Sifón"
    assert_includes response.body, "Pendiente de confirmar"
    patch correct_water_balance_admin_customer_path(@customer), params: { container_type_id: @type.id, new_balance: 5, reason: "Conteo confirmado" }
    assert_response :redirect
    assert_equal 5, @customer.customer_container_balances.find_by!(returnable_container_type: @type).quantity
    assert_equal 0, @customer.water_account_balance
    get water_balance_admin_customer_path(@customer), params: { container_type_id: @type.id }
    assert_response :success
    assert_includes response.body, "Conteo confirmado"
  end

  test "foreign container and driver cannot adjust a balance" do
    other = Company.create!(name: "Otra", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 1, water_price_12l: 1)
    patch correct_water_balance_admin_customer_path(@customer), params: { container_type_id: other.returnable_container_types.first.id, new_balance: 1, reason: "Conteo confirmado" }
    assert_response :not_found
    driver = @company.users.create!(name: "Chofer", email_address: "containers-ui-driver@test.com", password: "password123", role: "driver")
    post session_path, params: { email_address: driver.email_address, password: "password123" }
    patch correct_water_balance_admin_customer_path(@customer), params: { container_type_id: @type.id, new_balance: 1, reason: "Conteo confirmado" }
    assert_response :redirect
    assert_nil @customer.customer_container_balances.find_by(returnable_container_type: @type)
  end
end
