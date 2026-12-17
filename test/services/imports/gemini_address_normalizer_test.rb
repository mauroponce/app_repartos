require "test_helper"

class Imports::GeminiAddressNormalizerTest < ActiveSupport::TestCase
  setup do
    @lomas = Locality.create!(georef_id: "1", province_code: "AR-B", province_name: "Buenos Aires", department_name: "Lomas de Zamora", name: "Lomas de Zamora")
    @gerli_a = Locality.create!(georef_id: "2", province_code: "AR-B", province_name: "Buenos Aires", department_name: "Avellaneda", name: "Gerli")
    @gerli_l = Locality.create!(georef_id: "3", province_code: "AR-B", province_name: "Buenos Aires", department_name: "Lanús", name: "Gerli")
    @palermo = Locality.create!(georef_id: "4", province_code: "AR-C", province_name: "Ciudad Autónoma de Buenos Aires", department_name: "Comuna 14", name: "Palermo")
    @cordoba = Locality.create!(georef_id: "5", province_code: "AR-X", province_name: "Córdoba", department_name: "Capital", name: "Córdoba")

    @company = Company.create!(name: "Import SA", province_name: "Buenos Aires")
    admin = @company.users.create!(name: "Admin", email_address: "admin@import.test", password: "password123", role: "admin")
    @driver_juan = @company.users.create!(name: "Juan Pérez", email_address: "juan@import.test", password: "password123", role: "driver", active: true)
    @driver_inactive = @company.users.create!(name: "Pedro Inactivo", email_address: "pedro@import.test", password: "password123", role: "driver", active: false)

    @import = @company.customer_imports.create!(uploaded_by: admin)
    @row1 = @import.rows.create!(
      company: @company,
      row_number: 1,
      raw_data: {
        "Codigo" => "C-001",
        "Nombre / Razon Social" => "Bar Honduras",
        "Localidad" => "palermo",
        "Repartidor Habitual" => "Juan",
        "Dias de Entrega" => "Lunes, Jueves",
        "Frecuencia" => "Quincenal",
        "Franja Horaria" => "08:00 a 12:00",
        "Bultos Habituales" => "12",
        "Observaciones" => "Portón lateral"
      },
      normalized_name: "Bar",
      normalized_street: "Honduras"
    )
    @row2 = @import.rows.create!(
      company: @company,
      row_number: 2,
      raw_data: { "Localidad" => "cordoba", "Repartidor Habitual" => "Pedro" },
      normalized_name: "Kiosco",
      normalized_street: "Colón"
    )
  end

  test "el catálogo incluye localidades válidas, desambigua homónimos, excluye otras provincias y lista solo Repartidores activos" do
    normalizer = Imports::GeminiAddressNormalizer.new(company: @company, api_key: "x")
    lines = normalizer.catalog_lines.split("\n")
    assert_includes lines, "#{@palermo.id}|Palermo"
    assert_includes lines, "#{@gerli_l.id}|Gerli|Lanús"
    assert_not lines.any? { |l| l.include?("Córdoba") }

    driver_lines = normalizer.drivers_catalog_lines.split("\n")
    assert_includes driver_lines, "#{@driver_juan.id}|Juan Pérez"
    assert_not driver_lines.any? { |l| l.include?("Pedro Inactivo") }
  end

  test "envía responseSchema JSON a Gemini, valida locality_id y usual_driver_id contra catálogos y guarda raw_data[_parsed]" do
    captured_request_body = nil
    gemini_payload = [
      {
        "row_number" => 1,
        "normalized_code" => "C-001",
        "normalized_name" => "Bar Honduras",
        "normalized_phone" => "11 4444-5555",
        "normalized_street" => "Honduras",
        "normalized_street_number" => "5120",
        "normalized_address_details" => "PB",
        "locality_id" => @palermo.id,
        "gemini_notes" => "Normalizado OK",
        "parsed" => {
          "weekdays" => [ 1, 4 ],
          "interval_weeks" => 2,
          "time_window_mode" => "window",
          "preferred_time" => nil,
          "window_start" => "08:00",
          "window_end" => "12:00",
          "default_packages_count" => 12,
          "notes" => "Portón lateral",
          "usual_driver_id" => @driver_juan.id
        }
      },
      {
        "row_number" => 2,
        "normalized_code" => "C-002",
        "normalized_name" => "Kiosco Colón",
        "normalized_phone" => nil,
        "normalized_street" => "Av. Colón",
        "normalized_street_number" => "100",
        "normalized_address_details" => nil,
        "locality_id" => @cordoba.id, # fuera del catálogo de la empresa -> debe quedar nil
        "gemini_notes" => "Provincia externa",
        "parsed" => {
          "weekdays" => [],
          "interval_weeks" => 1,
          "time_window_mode" => "any",
          "usual_driver_id" => @driver_inactive.id # Repartidor inactivo -> debe rechazarse y quedar nil
        }
      }
    ]

    api_body = {
      "candidates" => [
        { "content" => { "parts" => [ { "text" => gemini_payload.to_json } ] } }
      ]
    }.to_json

    fake_response = Struct.new(:code, :body) do
      def is_a?(klass)
        klass == Net::HTTPSuccess || super
      end
    end.new("200", api_body)

    fake_http = Object.new
    fake_http.define_singleton_method(:use_ssl=) { |_| }
    fake_http.define_singleton_method(:open_timeout=) { |_| }
    fake_http.define_singleton_method(:read_timeout=) { |_| }
    fake_http.define_singleton_method(:request) do |req|
      captured_request_body = JSON.parse(req.body)
      fake_response
    end

    progress_updates = []
    original_http_new = Net::HTTP.method(:new)
    Net::HTTP.define_singleton_method(:new) { |*| fake_http }
    begin
      Imports::GeminiAddressNormalizer.new(company: @company, api_key: "test-gemini-key")
        .normalize_rows([ @row1, @row2 ]) { |count| progress_updates << count }
    ensure
      Net::HTTP.define_singleton_method(:new, original_http_new)
    end

    assert_equal [ 2 ], progress_updates
    assert_equal "application/json", captured_request_body.dig("generationConfig", "responseMimeType")
    assert_equal "ARRAY", captured_request_body.dig("generationConfig", "responseSchema", "type")

    @row1.reload
    assert_equal @palermo, @row1.locality
    assert_equal "5120", @row1.normalized_street_number
    assert_equal "C-001", @row1.raw_data["Codigo"] # conserva encabezados originales
    parsed1 = @row1.raw_data["_parsed"]
    assert_equal [ 1, 4 ], parsed1["weekdays"]
    assert_equal 2, parsed1["interval_weeks"]
    assert_equal "window", parsed1["time_window_mode"]
    assert_equal "08:00", parsed1["window_start"]
    assert_equal "12:00", parsed1["window_end"]
    assert_equal 12, parsed1["default_packages_count"]
    assert_equal @driver_juan.id, parsed1["usual_driver_id"]

    @row2.reload
    assert_nil @row2.locality
    assert_nil @row2.raw_data.dig("_parsed", "usual_driver_id")
  end

  test "usa partido, city y parseo determinístico de recurrencia/Repartidor cuando no hay GEMINI_API_KEY" do
    row_city = @import.rows.create!(
      company: @company,
      row_number: 3,
      raw_data: {
        "city" => "Lomas de Zamora",
        "Repartidor Habitual" => "Juan",
        "Dias de Entrega" => "Martes y Viernes",
        "Frecuencia" => "Semanal",
        "Franja Horaria" => "09:30",
        "Bultos Habituales" => "6"
      },
      normalized_name: "Café",
      normalized_street: "Laprida"
    )
    row_partido = @import.rows.create!(company: @company, row_number: 4, raw_data: { "partido" => "Palermo" }, normalized_name: "Resto", normalized_street: "Serrano")

    Imports::GeminiAddressNormalizer.new(company: @company, api_key: nil).normalize_rows([ row_city, row_partido ])

    row_city.reload
    assert_equal @lomas, row_city.locality
    assert_equal [ 2, 5 ], row_city.raw_data.dig("_parsed", "weekdays")
    assert_equal 1, row_city.raw_data.dig("_parsed", "interval_weeks")
    assert_equal "preferred", row_city.raw_data.dig("_parsed", "time_window_mode")
    assert_equal "09:30", row_city.raw_data.dig("_parsed", "preferred_time")
    assert_equal @driver_juan.id, row_city.raw_data.dig("_parsed", "usual_driver_id")
    assert_equal @palermo, row_partido.reload.locality
  end

  test "registra warning en Rails.logger ante respuestas HTTP no 2xx y aplica fallback" do
    normalizer = Imports::GeminiAddressNormalizer.new(company: @company, api_key: "fake-key")
    fake_response = Struct.new(:code, :body) do
      def is_a?(klass)
        return false if klass == Net::HTTPSuccess
        super
      end
    end.new("503", "Service Unavailable")

    fake_http = Object.new
    fake_http.define_singleton_method(:use_ssl=) { |_| }
    fake_http.define_singleton_method(:open_timeout=) { |_| }
    fake_http.define_singleton_method(:read_timeout=) { |_| }
    fake_http.define_singleton_method(:request) { |_| fake_response }

    warnings = []
    original_warn = Rails.logger.method(:warn)
    original_http_new = Net::HTTP.method(:new)
    Rails.logger.define_singleton_method(:warn) { |msg| warnings << msg }
    Net::HTTP.define_singleton_method(:new) { |*| fake_http }
    begin
      normalizer.normalize_rows([ @row1 ])
    ensure
      Rails.logger.define_singleton_method(:warn, original_warn)
      Net::HTTP.define_singleton_method(:new, original_http_new)
    end

    assert warnings.any? { |w| w.include?("HTTP 503") }
    assert_equal @palermo, @row1.reload.locality
  end
end
