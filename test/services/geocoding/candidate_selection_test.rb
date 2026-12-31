require "test_helper"

class GeocodingCandidateSelectionTest < ActiveSupport::TestCase
  Candidate = Geocoding::LocationiqClient::Candidate

  test "prioriza un resultado exacto y deduplica el mismo lugar" do
    exact = candidate(-34.7, -58.4)
    duplicate = candidate(-34.70002, -58.40002)
    approximate = candidate(-34.71, -58.41, precise: false)

    assert_equal [ exact ], Geocoding::CandidateSelection.display([ approximate, exact, duplicate ])
  end

  test "conserva la ambigüedad entre lugares distintos" do
    first = candidate(-34.7, -58.4)
    second = candidate(-34.71, -58.41)

    assert_nil Geocoding::CandidateSelection.unambiguous([ first, second ])
    assert_equal [ first, second ], Geocoding::CandidateSelection.display([ first, second ])
  end

  private

  def candidate(latitude, longitude, precise: true)
    Candidate.new(latitude: latitude, longitude: longitude, precise: precise,
      location_status: precise ? "confirmed" : "needs_review", precision: precise ? "house_number" : "street")
  end
end
