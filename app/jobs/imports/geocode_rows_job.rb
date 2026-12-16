module Imports
  class GeocodeRowsJob < ApplicationJob
    queue_as :geocoding
    limits_concurrency to: 1, key: ->(*_args) { "locationiq_global" }, duration: 15.minutes
    retry_on Geocoding::LocationiqClient::RateLimitError, wait: :polynomially_longer, attempts: 4

    def perform(customer_import_id)
      import = CustomerImport.find(customer_import_id)
      company = import.company
      min_interval = 1.0 / Rutahoy::Config.locationiq_rps
      client = Geocoding::LocationiqClient.new(min_interval: min_interval)
      customer_lookup = build_customer_lookup(company)

      rows = import.rows.includes(:locality).ordered.to_a

      rows.each_with_index do |row, index|
        # Si ya existe el cliente en la empresa y tiene ubicación confirmada manualmente, la heredamos y protegemos
        existing = find_locked_customer(customer_lookup, row)
        if existing&.location_manually_confirmed?
          row.update!(
            customer: existing,
            latitude: existing.latitude,
            longitude: existing.longitude,
            location_status: "confirmed",
            manually_confirmed: true,
            geocode_notes: "Coordenada protegida (confirmada manualmente en cliente existente)"
          )
          import.update_column(:processed_rows, index + 1)
          next
        end

        if row.normalized_street.blank? || row.locality.blank?
          row.update!(location_status: "unlocated", geocode_notes: "Falta calle o localidad válida")
          import.update_column(:processed_rows, index + 1)
          next
        end

        if client.configured?
          candidates = client.search_address(
            street: row.normalized_street,
            street_number: row.normalized_street_number,
            locality: row.locality,
            limit: 1
          )
          best = candidates.first
          if best
            row.update!(
              latitude: best.latitude,
              longitude: best.longitude,
              location_status: best.location_status, # confirmed (exacto) o needs_review
              manually_confirmed: false,
              geocode_notes: best.match_detail
            )
          else
            row.update!(
              latitude: nil,
              longitude: nil,
              location_status: "unlocated",
              geocode_notes: "LocationIQ no encontró resultados"
            )
          end
        else
          row.update!(location_status: "unlocated", geocode_notes: "LOCATIONIQ_API_KEY no configurada")
        end

        import.update_column(:processed_rows, index + 1)
      end

      import.recalculate_counters!
      import.update!(status: "ready_for_review")
    rescue Geocoding::LocationiqClient::RateLimitError
      raise
    rescue StandardError => e
      import&.update(status: "failed", error_message: "Error en geocodificación: #{e.message}")
      raise
    end

    private

    def build_customer_lookup(company)
      by_code = {}
      by_identity = {}

      company.customers.find_each do |customer|
        by_code[customer.code] = customer if customer.code.present?
        if customer.locality_id.present? && customer.name.present? && customer.street.present?
          key = [ customer.locality_id, customer.name.downcase.strip, customer.street.downcase.strip ]
          by_identity[key] ||= customer
        end
      end

      { by_code: by_code, by_identity: by_identity }
    end

    def find_locked_customer(lookup, row)
      if row.normalized_code.present?
        found = lookup[:by_code][row.normalized_code]
        return found if found
      end
      return nil if row.normalized_name.blank? || row.normalized_street.blank? || row.locality_id.blank?

      key = [ row.locality_id, row.normalized_name.downcase.strip, row.normalized_street.downcase.strip ]
      lookup[:by_identity][key]
    end
  end
end
