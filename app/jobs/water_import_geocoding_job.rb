class WaterImportGeocodingJob < ApplicationJob
  queue_as :geocoding
  limits_concurrency to: 1, key: ->(*_args) { "locationiq" }, group: "locationiq", duration: 20.minutes

  def perform(import_id, locationiq_client: nil)
    import = WaterWorkbookV2Import.find(import_id)
    client = locationiq_client || Geocoding::LocationiqClient.new(raise_errors: true)
    entries = import.water_import_locations.where(status: "pending").order(:id).limit(10).to_a
    entries.each do |entry|
      process_entry(entry, client)
    end
    if import.water_import_locations.exists?(status: "pending")
      self.class.perform_later(import.id)
    end
  end

  private

  def process_entry(entry, client)
    customer = entry.customer
    address = WaterImportLocation.address_for(customer)
    if customer.location_status == "confirmed" || customer.location_manually_confirmed?
      entry.update!(status: "protected")
      return
    end
    unless address == entry.address_snapshot
      entry.update!(status: "stale")
      return
    end
    if customer.street.blank? || customer.locality.blank?
      entry.update!(status: "not_found")
      return
    end
    unless client.configured?
      entry.update!(status: "error")
      return
    end

    cached = entry.water_workbook_v2_import.water_import_locations.where(address_snapshot: address, status: %w[exact review not_found]).where.not(id: entry.id).first
    candidates = if cached
      nil
    else
      lookup(client, customer)
    end
    customer.with_lock do
      if customer.location_status == "confirmed" || customer.location_manually_confirmed?
        entry.update!(status: "protected")
      elsif WaterImportLocation.address_for(customer) != address
        entry.update!(status: "stale")
      elsif cached
        entry.update!(status: cached.status, found_address: cached.found_address, latitude: cached.latitude, longitude: cached.longitude)
        apply_exact_location(customer, entry) if cached.status == "exact"
      elsif candidates.empty?
        entry.update!(status: "not_found")
      else
        candidate = Geocoding::CandidateSelection.unambiguous(candidates) || Geocoding::CandidateSelection.preferred(candidates).first
        exact = candidate == Geocoding::CandidateSelection.unambiguous(candidates) && candidate.precise && candidate.location_status == "confirmed"
        entry.update!(status: exact ? "exact" : "review", found_address: candidate.display_name,
          latitude: candidate.latitude, longitude: candidate.longitude)
        apply_exact_location(customer, entry) if exact
      end
    end
  rescue Geocoding::LocationiqClient::RateLimitError, Geocoding::LocationiqClient::TemporaryError,
      IOError, SystemCallError, Timeout::Error, OpenSSL::SSL::SSLError
    entry.update!(status: "error")
  end

  def lookup(client, customer)
    attempts = 0
    begin
      attempts += 1
      client.forward_geocode(street: customer.street, street_number: customer.street_number, locality: customer.locality,
        province_name: customer.locality.province_name, limit: 3)
    rescue Geocoding::LocationiqClient::RateLimitError
      raise if attempts >= 3

      sleep(attempts)
      retry
    end
  end

  def apply_exact_location(customer, entry)
    customer.apply_location!(latitude: entry.latitude, longitude: entry.longitude, status: "confirmed", precision: "house_number")
  end
end
