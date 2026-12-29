require "test_helper"

class DriverCustomerGeocodingJobTest < ActiveSupport::TestCase
  test "una coincidencia de calle sin altura no confirma el pin" do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "José Mármol")
    company = Company.create!(name: "Sodería", province_name: "Buenos Aires", business_type: "water_delivery",
      water_price_20l: 1000, water_price_12l: 700)
    customer = company.customers.create!(name: "Casa", street: "Bynnon", street_number: "1800", locality: locality)
    candidate = Geocoding::LocationiqClient::Candidate.new(latitude: -34.78, longitude: -58.39,
      location_status: "needs_review", precise: false, precision: "street")
    client = Object.new
    client.define_singleton_method(:configured?) { true }
    client.define_singleton_method(:forward_geocode) { |**| [ candidate ] }

    DriverCustomerGeocodingJob.perform_now(customer.id, locationiq_client: client)

    assert_equal "needs_review", customer.reload.location_status
    assert_equal "street", customer.location_precision
    assert_not customer.location_manually_confirmed?
  end
end
