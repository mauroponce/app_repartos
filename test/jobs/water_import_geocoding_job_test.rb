require "test_helper"

class WaterImportGeocodingJobTest < ActiveSupport::TestCase
  setup do
    @locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Banfield")
    @company = Company.create!(name: "Agua", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 1000, water_price_12l: 800)
    @actor = User.create!(name: "Operador", email_address: "geo@test.local", role: "super_admin", password: "password123")
    @import = WaterWorkbookV2Import.create!(company: @company, actor: @actor, import_key: SecureRandom.uuid, content_digest: "content", review_digest: "review", reference_date: Date.current, confirmed_at: Time.current)
  end

  test "procesa 300 clientes, distingue resultados y recupera errores sin duplicar" do
    entries = 300.times.map do |index|
      customer = @company.customers.create!(name: "Cliente #{index}", street: "Calle #{index}", street_number: "123", locality: @locality)
      @import.water_import_locations.create!(company: @company, customer: customer, address_snapshot: WaterImportLocation.address_for(customer))
    end
    client = Object.new
    client.define_singleton_method(:configured?) { true }
    client.define_singleton_method(:forward_geocode) do |street:, **|
      number = street.split.last.to_i
      raise Geocoding::LocationiqClient::TemporaryError if number == 3
      next [] if number == 2
      candidate = Geocoding::LocationiqClient::Candidate.new(display_name: street, latitude: -34.7, longitude: -58.4, location_status: "confirmed", precise: true)
      number == 1 ? [ candidate, candidate ] : [ candidate ]
    end
    30.times { WaterImportGeocodingJob.perform_now(@import.id, locationiq_client: client) }
    assert_equal "exact", entries[0].reload.status
    assert_equal "confirmed", entries[0].customer.reload.location_status
    assert_not entries[0].customer.location_manually_confirmed?
    assert_equal [ -34.7, -58.4 ], entries[0].customer.coordinates
    assert_equal "review", entries[1].reload.status
    assert_equal "not_found", entries[2].reload.status
    assert_equal "unlocated", entries[2].customer.reload.location_status
    assert_nil entries[2].customer.coordinates
    assert_equal "error", entries[3].reload.status
    assert_equal 297, @import.water_import_locations.where(status: "exact").count
    assert_equal 297, @company.customers.where(location_status: "confirmed").count
    WaterImportGeocodingJob.perform_now(@import.id, locationiq_client: client)
    assert_equal 300, @import.water_import_locations.count
    assert_equal "error", entries[3].reload.status
  end

  test "protege ubicación manual y descarta cambios de domicilio durante la consulta" do
    customer = @company.customers.create!(name: "Casa", street: "Mitre", street_number: "10", locality: @locality)
    entry = @import.water_import_locations.create!(company: @company, customer: customer, address_snapshot: WaterImportLocation.address_for(customer))
    client = Object.new
    client.define_singleton_method(:configured?) { true }
    client.define_singleton_method(:forward_geocode) do |**|
      customer.update!(street: "Otra")
      [ Geocoding::LocationiqClient::Candidate.new(display_name: "Mitre", latitude: -34.7, longitude: -58.4, location_status: "confirmed", precise: true) ]
    end
    WaterImportGeocodingJob.perform_now(@import.id, locationiq_client: client)
    assert_equal "stale", entry.reload.status
    assert_nil customer.reload.latitude
    entry.update!(status: "pending", address_snapshot: WaterImportLocation.address_for(customer))
    customer.apply_location!(latitude: -34.6, longitude: -58.5, status: "confirmed", manual: true)
    WaterImportGeocodingJob.perform_now(@import.id, locationiq_client: client)
    assert_equal "protected", entry.reload.status
    assert_equal(-34.6, customer.reload.latitude.to_f)
  end

  test "reintenta el límite del proveedor y continúa luego de una interrupción" do
    customer = @company.customers.create!(name: "Casa", street: "Mitre", street_number: "10", locality: @locality)
    entry = @import.water_import_locations.create!(company: @company, customer: customer, address_snapshot: WaterImportLocation.address_for(customer))
    client = Object.new
    client.define_singleton_method(:configured?) { true }
    interrupted_client = Object.new
    interrupted_client.define_singleton_method(:configured?) { true }
    interrupted_client.define_singleton_method(:forward_geocode) { |**| raise "interrupción" }
    assert_raises(RuntimeError) { WaterImportGeocodingJob.perform_now(@import.id, locationiq_client: interrupted_client) }
    assert_equal "pending", entry.reload.status
    calls = 0
    client.define_singleton_method(:forward_geocode) do |**|
      calls += 1
      raise Geocoding::LocationiqClient::RateLimitError if calls < 3
      []
    end
    job = WaterImportGeocodingJob.new
    job.define_singleton_method(:sleep) { |_| }
    job.perform(@import.id, locationiq_client: client)
    assert_equal 3, calls
    assert_equal "not_found", entry.reload.status
    entry.update!(status: "pending")
    job.perform(@import.id, locationiq_client: client)
    assert_equal "not_found", entry.reload.status
    assert_equal 1, @import.water_import_locations.count
  end
end
