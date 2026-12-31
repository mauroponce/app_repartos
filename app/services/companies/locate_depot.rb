module Companies
  # Ubica el depósito con LocationIQ sin exigir una confirmación rutinaria.
  class LocateDepot
    def self.call(company, client: Geocoding::LocationiqClient.new, retry_errors: false)
      new(company, client, retry_errors).call
    end

    def initialize(company, client, retry_errors = false)
      @company = company
      @client = client
      @retry_errors = retry_errors
    end

    # Devuelve true si se guardaron coordenadas del domicilio vigente.
    def call
      return false unless @client.configured?
      return false if @company.depot_street.blank? || @company.depot_locality.blank?
      address = [ @company.depot_street, @company.depot_street_number, @company.depot_locality_id, @company.province_name ]

      candidates = @client.search_address(
        street: @company.depot_street,
        street_number: @company.depot_street_number,
        locality: @company.depot_locality,
        limit: 3
      )
      candidate = Geocoding::CandidateSelection.unambiguous(candidates)
      return false unless candidate

      applied = false
      @company.with_lock do
        if [ @company.depot_street, @company.depot_street_number, @company.depot_locality_id, @company.province_name ] == address && @company.depot_coordinates.nil?
          @company.update!(depot_latitude: candidate.latitude, depot_longitude: candidate.longitude,
            depot_location_confirmed: candidate.precise, depot_location_manually_confirmed: false)
          applied = true
        end
      end
      applied
    rescue Geocoding::LocationiqClient::RateLimitError, Geocoding::LocationiqClient::TemporaryError => e
      raise if @retry_errors

      Rails.logger.warn("[LocateDepot] Empresa #{@company.id}: #{e.message}")
      false
    rescue StandardError => e
      Rails.logger.warn("[LocateDepot] Empresa #{@company.id}: #{e.message}")
      false
    end
  end
end
