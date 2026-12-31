module Geocoding
  module LocationToken
    module_function

    def issue(candidate:, street:, street_number:, locality_id:, company_id:)
      verifier.generate({
        address: address(street, street_number, locality_id), company_id: company_id,
        latitude: candidate.latitude, longitude: candidate.longitude,
        status: candidate.location_status, precision: candidate.precision
      }, expires_in: 30.minutes)
    end

    def read(token, street:, street_number:, locality_id:, company_id:)
      data = verifier.verified(token)
      return nil unless data && data["address"] == address(street, street_number, locality_id)
      return nil unless data["company_id"] == company_id
      return nil unless %w[confirmed needs_review].include?(data["status"])
      return nil unless %w[house_number street area].include?(data["precision"])
      return nil if data["status"] == "confirmed" && data["precision"] != "house_number"

      data.symbolize_keys
    end

    def address(street, street_number, locality_id)
      [ street, street_number, locality_id ].map { |part| part.to_s.strip.squish.downcase }
    end

    def verifier
      Rails.application.message_verifier("geocoded_location")
    end
  end
end
