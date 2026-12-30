require "test_helper"

class CustomerGeocodeLookupTest < ActionDispatch::IntegrationTest
  setup do
    @locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Banfield")
    company = Company.create!(name: "Distribuidora", province_name: "Buenos Aires")
    admin = company.users.create!(name: "Admin", email_address: "geocode-admin@test.com", password: "password123", role: "admin")
    post session_path, params: { email_address: admin.email_address, password: "password123" }
  end

  test "una limitación del proveedor devuelve un error recuperable" do
    client = Object.new
    client.define_singleton_method(:configured?) { true }
    client.define_singleton_method(:search_address) { |**| raise Geocoding::LocationiqClient::RateLimitError }

    original_new = Geocoding::LocationiqClient.method(:new)
    Geocoding::LocationiqClient.define_singleton_method(:new) { client }
    begin
      post geocode_lookup_admin_customers_path, params: {
        street: "Mitre", street_number: "2000", locality_id: @locality.id
      }, as: :json
    ensure
      Geocoding::LocationiqClient.define_singleton_method(:new, original_new)
    end

    assert_response :service_unavailable
    assert_includes response.parsed_body.fetch("error"), "Probá de nuevo"
  end
end
