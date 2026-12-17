require "test_helper"

class CustomerImportProcessJobTest < ActiveSupport::TestCase
  include ActionCable::TestHelper

  setup do
    @lomas = Locality.create!(georef_id: "101", province_code: "AR-B", province_name: "Buenos Aires", department_name: "Lomas de Zamora", name: "Lomas de Zamora", latitude: -34.7609, longitude: -58.4063)
    @fiorito = Locality.create!(georef_id: "102", province_code: "AR-B", province_name: "Buenos Aires", department_name: "Lomas de Zamora", name: "Villa Fiorito", latitude: -34.7111, longitude: -58.4397)

    @company = Company.create!(name: "Distribuidora Sur", province_name: "Buenos Aires")
    @admin = @company.users.create!(name: "Admin", email_address: "admin_job@test.com", password: "password123", role: "admin")
    @driver = @company.users.create!(name: "Juan", email_address: "juan_job@test.com", password: "password123", role: "driver", active: true)
  end

  test "ejecuta las 2 etapas (Gemini + LocationIQ), emite Turbo Streams y deja status ready_for_review con contadores exactos" do
    import = @company.customer_imports.create!(uploaded_by: @admin, status: "pending", total_rows: 3)
    row_exact = import.rows.create!(
      company: @company, row_number: 2,
      raw_data: { "Codigo" => "C-001", "Nombre / Razon Social" => "La Espiga", "Direccion" => "Av. Hipólito Yrigoyen 8420", "Localidad" => "Lomas de Zamora", "Repartidor Habitual" => "Juan", "Dias de Entrega" => "Lunes, Jueves", "Frecuencia" => "Semanal", "Franja Horaria" => "Mañana" }
    )
    row_approx = import.rows.create!(
      company: @company, row_number: 3,
      raw_data: { "Codigo" => "C-010", "Nombre / Razon Social" => "Mercado Sur", "Direccion" => "Camino Negro y Recondo", "Localidad" => "Villa Fiorito" }
    )
    row_invalid_loc = import.rows.create!(
      company: @company, row_number: 4,
      raw_data: { "Codigo" => "C-099", "Nombre / Razon Social" => "Sin Localidad", "Direccion" => "Mitre 100", "Localidad" => "Bariloche" }
    )

    fake_normalizer = Imports::GeminiAddressNormalizer.new(company: @company, api_key: nil)

    fake_client = Object.new
    fake_client.define_singleton_method(:configured?) { true }
    fake_client.define_singleton_method(:forward_geocode) do |street:, street_number:, locality:, province_name:, limit: 1|
      if street_number == "8420"
        [
          Geocoding::LocationiqClient::Candidate.new(
            display_name: "Av. Hipólito Yrigoyen 8420, Lomas de Zamora",
            latitude: -34.7611,
            longitude: -58.4035,
            location_status: "confirmed",
            match_detail: "Coincidencia exacta de calle y altura"
          )
        ]
      else
        [
          Geocoding::LocationiqClient::Candidate.new(
            display_name: "Camino Negro, Villa Fiorito",
            latitude: -34.7123,
            longitude: -58.4456,
            location_status: "needs_review",
            match_detail: "Coincidencia aproximada (revisar altura/pin)"
          )
        ]
      end
    end

    stream = Turbo::StreamsChannel.send(:stream_name_from, import.stream_key)
    broadcasts_before = broadcasts(stream).size

    CustomerImportProcessJob.perform_now(import.id, locationiq_client: fake_client, normalizer: fake_normalizer)

    messages = broadcasts(stream)
    assert_operator messages.size, :>, broadcasts_before, "Debe emitir actualizaciones por Turbo::StreamsChannel"
    assert messages.any? { |m| m.include?("progress_customer_import_#{import.id}") }
    assert messages.last.include?("workspace_customer_import_#{import.id}")

    import.reload
    assert_equal "ready_for_review", import.status
    assert_equal 3, import.total_rows
    assert_equal 3, import.processed_rows
    assert_equal 1, import.confirmed_count
    assert_equal 1, import.needs_review_count
    assert_equal 1, import.unlocated_count

    assert_equal "confirmed", row_exact.reload.location_status
    assert_equal @driver.id, row_exact.raw_data.dig("_parsed", "usual_driver_id")
    assert_equal "needs_review", row_approx.reload.location_status
    assert_equal "unlocated", row_invalid_loc.reload.location_status
  end

  test "marca status failed y guarda error_message cuando ocurre una excepción fatal" do
    import = @company.customer_imports.create!(uploaded_by: @admin, status: "pending", total_rows: 1)
    import.rows.create!(company: @company, row_number: 2, raw_data: { "Nombre / Razon Social" => "Test" })

    failing_normalizer = Object.new
    failing_normalizer.define_singleton_method(:normalize_rows) { |_rows| raise StandardError, "Fallo crítico simulado" }

    assert_raises(StandardError) do
      CustomerImportProcessJob.perform_now(import.id, normalizer: failing_normalizer)
    end

    import.reload
    assert_equal "failed", import.status
    assert_includes import.error_message, "Fallo crítico simulado"
  end
end
