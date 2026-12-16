module Imports
  class ProcessImportJob < ApplicationJob
    queue_as :default

    def perform(customer_import_id)
      import = CustomerImport.find(customer_import_id)
      company = import.company

      return unless import.source_file.attached?

      import.update!(status: "normalizing", error_message: nil)

      parsed_rows = import.source_file.open do |file|
        Imports::ParseSpreadsheet.new(
          io: file,
          filename: import.source_file.filename.to_s
        ).call
      end

      if parsed_rows.empty?
        import.update!(status: "failed", error_message: "El archivo no contiene filas válidas para importar.")
        return
      end

      ActiveRecord::Base.transaction do
        import.rows.delete_all
        parsed_rows.each do |entry|
          ext = entry[:extracted]
          loc = Locality.find_in_province(company.service_province_names, ext[:locality])
          import.rows.create!(
            company: company,
            row_number: entry[:row_number],
            raw_data: entry[:raw_data],
            normalized_name: ext[:name],
            normalized_code: ext[:code],
            normalized_phone: ext[:phone],
            normalized_street: ext[:street],
            normalized_street_number: ext[:street_number],
            normalized_address_details: ext[:address_details],
            locality: loc,
            location_status: "unlocated"
          )
        end
        import.update!(total_rows: parsed_rows.size, processed_rows: 0)
      end

      # Paso 1: Normalización con gemini-3.5-flash-lite contra catálogo de localidades de la provincia
      Imports::GeminiAddressNormalizer.new(company: company).normalize_rows(import.rows.ordered.to_a)

      import.recalculate_counters!
      import.update!(status: "geocoding")

      # Paso 2: Encolar geocodificación con rate limiting en cola dedicada
      Imports::GeocodeRowsJob.perform_later(import.id)
    rescue StandardError => e
      import&.update(status: "failed", error_message: "Error procesando archivo: #{e.message}")
      raise
    end
  end
end
