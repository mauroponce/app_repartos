require "test_helper"

class CustomerGeolocationTest < ActionDispatch::IntegrationTest
  setup do
    @locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Banfield")
    @company = Company.create!(name: "Agua ubicación", province_name: "Buenos Aires", business_type: "water_delivery",
      water_price_20l: 1000, water_price_12l: 700)
    admin = @company.users.create!(name: "Admin", email_address: "admin-geoloc@test.local", password: "Password123!", role: "admin")
    post session_path, params: { email_address: admin.email_address, password: "Password123!" }
  end

  test "guarda ubicación exacta automática sin declararla manual" do
    post admin_customers_path, params: {
      work_mode: "one_off", geocoded_location_token: token_for("100"),
      customer: { name: "Casa", street: "Mitre", street_number: "100", locality_id: @locality.id,
        latitude: "-34.7", longitude: "-58.4", location_precision: "house_number" }
    }

    assert_response :redirect
    customer = @company.customers.find_by!(name: "Casa")
    assert_equal "confirmed", customer.location_status
    assert_equal "house_number", customer.location_precision
    assert_not customer.location_manually_confirmed?
  end

  test "descarta coordenadas de otro domicilio y permite guardar" do
    post admin_customers_path, params: {
      work_mode: "one_off", geocoded_location_token: token_for("100"),
      customer: { name: "Casa", street: "Mitre", street_number: "200", locality_id: @locality.id,
        latitude: "-34.7", longitude: "-58.4", location_precision: "house_number" }
    }

    assert_response :redirect
    customer = @company.customers.find_by!(name: "Casa")
    assert_nil customer.coordinates
    assert_equal "unlocated", customer.location_status
  end

  test "una ubicación de calle queda aproximada y navega por domicilio escrito" do
    candidate = Geocoding::LocationiqClient::Candidate.new(latitude: -34.72, longitude: -58.42,
      location_status: "needs_review", precision: "street")
    token = Geocoding::LocationToken.issue(candidate: candidate, street: "Belgrano", street_number: "45",
      locality_id: @locality.id, company_id: @company.id)
    post admin_customers_path, params: {
      work_mode: "one_off", geocoded_location_token: token,
      customer: { name: "Casa aproximada", street: "Belgrano", street_number: "45", locality_id: @locality.id,
        latitude: "-34.72", longitude: "-58.42", location_precision: "street" }
    }

    assert_response :redirect
    customer = @company.customers.find_by!(name: "Casa aproximada")
    assert_equal "needs_review", customer.location_status
    assert_not customer.navigation_coordinates?
    assert_nil @company.stops.new(customer: customer, scheduled_date: Date.current).coordinates
  end

  private

  def token_for(number)
    candidate = Geocoding::LocationiqClient::Candidate.new(latitude: -34.7, longitude: -58.4,
      location_status: "confirmed", precision: "house_number")
    Geocoding::LocationToken.issue(candidate: candidate, street: "Mitre", street_number: number,
      locality_id: @locality.id, company_id: @company.id)
  end
end
