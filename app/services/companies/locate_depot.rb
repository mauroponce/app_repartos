module Companies
  # Ubica el depósito con LocationIQ al dar de alta la empresa. Queda sin confirmar
  # (depot_location_confirmed = false) hasta que el admin ajuste el pin en Configuración.
  class LocateDepot
    def self.call(company, client: Geocoding::LocationiqClient.new)
      new(company, client).call
    end

    def initialize(company, client)
      @company = company
      @client = client
    end

    # Devuelve true si se obtuvieron coordenadas.
    def call
      return false unless @client.configured?
      return false if @company.depot_street.blank? || @company.depot_locality.blank?

      candidate = @client.search_address(
        street: @company.depot_street,
        street_number: @company.depot_street_number,
        locality: @company.depot_locality,
        limit: 1
      ).first
      return false unless candidate

      @company.update!(depot_latitude: candidate.latitude, depot_longitude: candidate.longitude, depot_location_confirmed: false)
      true
    rescue StandardError => e
      Rails.logger.warn("[LocateDepot] Empresa #{@company.id}: #{e.message}")
      false
    end
  end
end
