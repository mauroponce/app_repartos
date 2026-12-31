require "test_helper"

class Geocoding::LocationTokenTest < ActiveSupport::TestCase
  test "acepta solamente el resultado firmado para el domicilio consultado" do
    candidate = Geocoding::LocationiqClient::Candidate.new(latitude: -34.7, longitude: -58.4,
      location_status: "confirmed", precision: "house_number")
    token = Geocoding::LocationToken.issue(candidate: candidate, street: "Mitre", street_number: "100", locality_id: 12, company_id: 8)

    result = Geocoding::LocationToken.read(token, street: " mitre ", street_number: "100", locality_id: 12, company_id: 8)
    assert_equal "confirmed", result[:status]
    assert_equal "house_number", result[:precision]
    assert_nil Geocoding::LocationToken.read(token, street: "Mitre", street_number: "101", locality_id: 12, company_id: 8)
    assert_nil Geocoding::LocationToken.read(token, street: "Mitre", street_number: "100", locality_id: 13, company_id: 8)
    assert_nil Geocoding::LocationToken.read(token, street: "Mitre", street_number: "100", locality_id: 12, company_id: 9)
    assert_nil Geocoding::LocationToken.read("alterado", street: "Mitre", street_number: "100", locality_id: 12, company_id: 8)
  end
end
