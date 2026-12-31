class CustomerImportProcessJob < ApplicationJob
  queue_as :geocoding
  limits_concurrency to: 1, key: ->(*_args) { "locationiq" }, group: "locationiq", duration: 20.minutes

  def perform(customer_import_id, locationiq_client: nil, normalizer: nil)
    import = CustomerImport.find(customer_import_id)
    company = import.company

    ensure_rows_loaded!(import, company)
    rows = import.rows.ordered.to_a

    if rows.empty?
      import.update!(status: "failed", error_message: "El archivo no contiene filas válidas para importar.")
      import.broadcast_workspace!
      return
    end

    # Etapa 1: Normalización local por lotes
    import.update!(
      status: "normalizing",
      total_rows: rows.size,
      processed_rows: 0,
      error_message: nil
    )
    import.broadcast_progress!

    address_normalizer = normalizer || Imports::AddressNormalizer.new(company: company)
    address_normalizer.normalize_rows(rows) do |processed_count|
      import.update!(processed_rows: processed_count)
      import.broadcast_progress!
    end

    # Etapa 2: Geocodificación en LocationIQ con rate limiting
    rows = import.rows.includes(:locality).ordered.to_a
    import.update!(
      status: "geocoding",
      total_rows: rows.size,
      processed_rows: 0,
      confirmed_count: 0,
      needs_review_count: 0,
      unlocated_count: 0
    )
    import.broadcast_progress!

    rps = Rutahoy::Config.locationiq_rps
    min_interval = rps.positive? ? (1.0 / rps) : 0.5
    client = locationiq_client || Geocoding::LocationiqClient.new(min_interval: min_interval)

    confirmed = 0
    needs_review = 0
    unlocated = 0

    rows.each_with_index do |row, index|
      geocode_single_row!(row, company: company, client: client)

      case row.location_status
      when "confirmed" then confirmed += 1
      when "needs_review" then needs_review += 1
      else unlocated += 1
      end

      import.update!(
        processed_rows: index + 1,
        confirmed_count: confirmed,
        needs_review_count: needs_review,
        unlocated_count: unlocated
      )
      import.broadcast_progress!
    end

    import.recalculate_counters!
    import.update!(status: "ready_for_review", processed_rows: import.total_rows)
    import.broadcast_workspace!
  rescue StandardError => e
    if import
      import.update(status: "failed", error_message: "Error procesando importación: #{e.message}")
      import.broadcast_workspace!
    end
    raise
  end

  private

  def ensure_rows_loaded!(import, company)
    return if import.rows.exists? || !import.source_file.attached?

    parsed_rows = import.source_file.open do |file|
      Imports::ParseSpreadsheet.new(
        io: file,
        filename: import.source_file.filename.to_s
      ).call
    end

    ActiveRecord::Base.transaction do
      parsed_rows.each do |entry|
        ext = entry[:extracted] || {}
        water_values, water_error = Imports::WaterQuantities.parse(ext, enabled: company.water_enabled?)
        opening_values, opening_error = Imports::WaterOpeningAmounts.parse(ext, enabled: company.water_delivery?)
        import.rows.create!(
          company: company,
          row_number: entry[:row_number],
          raw_data: entry[:raw_data].merge("_water_import_error" => [ water_error, opening_error ].compact.join(" ").presence).compact,
          normalized_name: ext[:name],
          normalized_external_code: ext[:external_code],
          normalized_phone: ext[:phone],
          normalized_street: ext[:street],
          normalized_street_number: ext[:street_number],
          normalized_address_details: ext[:address_details],
          **water_values,
          **opening_values,
          location_status: "unlocated"
        )
      end
      import.update!(total_rows: parsed_rows.size, processed_rows: 0)
    end
  end

  def geocode_single_row!(row, company:, client:)
    if row.normalized_street.blank? || row.locality.blank?
      row.update!(
        latitude: nil,
        longitude: nil,
        location_status: "unlocated",
        geocode_notes: "Falta calle o localidad válida"
      )
      return
    end

    unless client.configured?
      row.update!(
        latitude: nil,
        longitude: nil,
        location_status: "unlocated",
        geocode_notes: "La búsqueda de ubicaciones no está disponible"
      )
      return
    end

    candidates = fetch_with_rate_limit_retry(client, row, company)
    best = Geocoding::CandidateSelection.unambiguous(candidates) || Geocoding::CandidateSelection.preferred(candidates).first

    if best
      ambiguous = Geocoding::CandidateSelection.unambiguous(candidates).nil?
      row.update!(
        latitude: best.latitude,
        longitude: best.longitude,
        location_status: ambiguous ? "needs_review" : best.location_status,
        manually_confirmed: false,
        raw_data: row.raw_data.merge("_geocode_precision" => best.precision),
        geocode_notes: ambiguous ? "Varios resultados posibles; revisar pin" : best.match_detail
      )
    else
      row.update!(
        latitude: nil,
        longitude: nil,
        location_status: "unlocated",
        geocode_notes: "No encontramos ese domicilio"
      )
    end
  end

  def fetch_with_rate_limit_retry(client, row, company)
    attempts = 0
    begin
      attempts += 1
      client.forward_geocode(
        street: row.normalized_street,
        street_number: row.normalized_street_number,
        locality: row.locality,
        province_name: row.locality.province_name.presence || company.province_name,
        limit: 3
      )
    rescue Geocoding::LocationiqClient::RateLimitError
      raise if attempts >= 3

      sleep(1.0 * attempts)
      retry
    end
  end
end
