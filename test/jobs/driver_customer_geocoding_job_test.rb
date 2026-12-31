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

  test "una búsqueda tardía conserva la corrección manual" do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Banfield")
    company = Company.create!(name: "Sodería manual", province_name: "Buenos Aires", business_type: "water_delivery",
      water_price_20l: 1000, water_price_12l: 700)
    customer = company.customers.create!(name: "Casa", street: "Mitre", street_number: "100", locality: locality)
    candidate = Geocoding::LocationiqClient::Candidate.new(latitude: -34.7, longitude: -58.4,
      location_status: "confirmed", precise: true, precision: "house_number")
    client = Object.new
    client.define_singleton_method(:configured?) { true }
    client.define_singleton_method(:forward_geocode) do |**|
      customer.apply_location!(latitude: -34.71, longitude: -58.41, status: "confirmed", manual: true)
      [ candidate ]
    end

    DriverCustomerGeocodingJob.perform_now(customer.id, locationiq_client: client)
    assert_equal [ -34.71, -58.41 ], customer.reload.coordinates
    assert customer.location_manually_confirmed?
  end

  test "una búsqueda tardía no ubica un domicilio editado" do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Banfield")
    company = Company.create!(name: "Sodería editada", province_name: "Buenos Aires", business_type: "water_delivery",
      water_price_20l: 1000, water_price_12l: 700)
    customer = company.customers.create!(name: "Casa", street: "Mitre", street_number: "100", locality: locality)
    candidate = Geocoding::LocationiqClient::Candidate.new(latitude: -34.7, longitude: -58.4,
      location_status: "confirmed", precise: true, precision: "house_number")
    client = Object.new
    client.define_singleton_method(:configured?) { true }
    client.define_singleton_method(:forward_geocode) do |**|
      customer.update!(street_number: "200")
      [ candidate ]
    end

    DriverCustomerGeocodingJob.perform_now(customer.id, locationiq_client: client)
    assert_nil customer.reload.coordinates
  end

  test "ubica al cliente con historial sin cambiar la visita cerrada" do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Banfield")
    company = Company.create!(name: "Sodería histórica", province_name: "Buenos Aires", business_type: "water_delivery",
      water_price_20l: 1000, water_price_12l: 700)
    customer = company.customers.create!(name: "Casa", street: "Mitre", street_number: "100", locality: locality)
    stop = company.stops.create!(customer: customer, scheduled_date: Date.yesterday, status: "visited", completed_at: Time.current)
    old_address = stop.visit_address
    candidate = Geocoding::LocationiqClient::Candidate.new(latitude: -34.7, longitude: -58.4,
      location_status: "confirmed", precise: true, precision: "house_number")
    client = Object.new
    client.define_singleton_method(:configured?) { true }
    client.define_singleton_method(:forward_geocode) { |**| [ candidate ] }

    DriverCustomerGeocodingJob.perform_now(customer.id, locationiq_client: client)
    assert_equal [ -34.7, -58.4 ], customer.reload.coordinates
    assert_equal old_address, stop.reload.visit_address
    assert_nil stop.visit_coordinates
    customer.update!(street_number: "200")
    assert_equal old_address, stop.reload.visit_address
  end
end
