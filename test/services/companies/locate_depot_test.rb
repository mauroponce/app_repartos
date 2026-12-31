require "test_helper"

class Companies::LocateDepotTest < ActiveSupport::TestCase
  test "no reemplaza un pin ajustado mientras se buscaba el depósito" do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Banfield")
    company = Company.create!(name: "Depósito", province_name: "Buenos Aires", depot_street: "Mitre",
      depot_street_number: "100", depot_locality: locality)
    candidate = Geocoding::LocationiqClient::Candidate.new(latitude: -34.7, longitude: -58.4, precise: true)
    client = Object.new
    client.define_singleton_method(:configured?) { true }
    client.define_singleton_method(:search_address) do |**|
      company.update!(depot_latitude: -34.71, depot_longitude: -58.41, depot_location_confirmed: true,
        depot_location_manually_confirmed: true)
      [ candidate ]
    end

    assert_not Companies::LocateDepot.call(company, client: client)
    assert_equal [ -34.71, -58.41 ], company.reload.depot_coordinates
    assert_equal company.depot_coordinates, company.routing_depot_coordinates
    assert company.depot_location_manually_confirmed?
  end

  test "un depósito aproximado no se usa para calcular recorridos" do
    Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Banfield")
    company = Company.create!(name: "Depósito aproximado", province_name: "Buenos Aires",
      depot_latitude: -34.7, depot_longitude: -58.4, depot_location_confirmed: false)
    assert_equal [ -34.7, -58.4 ], company.depot_coordinates
    assert_nil company.routing_depot_coordinates
  end

  test "una coincidencia exacta automática no se declara ajuste manual" do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Banfield")
    company = Company.create!(name: "Depósito exacto", province_name: "Buenos Aires", depot_street: "Mitre",
      depot_street_number: "100", depot_locality: locality)
    candidate = Geocoding::LocationiqClient::Candidate.new(latitude: -34.7, longitude: -58.4, precise: true)
    client = Object.new
    client.define_singleton_method(:configured?) { true }
    client.define_singleton_method(:search_address) { |**| [ candidate ] }

    assert Companies::LocateDepot.call(company, client: client)
    assert company.reload.depot_location_confirmed?
    assert_not company.depot_location_manually_confirmed?
    assert_equal [ -34.7, -58.4 ], company.routing_depot_coordinates
  end
end
