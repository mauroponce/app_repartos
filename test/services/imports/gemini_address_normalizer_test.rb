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
    @import = @company.customer_imports.create!(uploaded_by: admin)
    @row1 = @import.rows.create!(company: @company, row_number: 1, raw_data: { "localidad" => "palermo" }, normalized_name: "Bar", normalized_street: "Honduras")
    @row2 = @import.rows.create!(company: @company, row_number: 2, raw_data: { "localidad" => "cordoba" }, normalized_name: "Kiosco", normalized_street: "Colón")
  end

  test "el catálogo incluye AMBA, desambigua homónimos y excluye otras provincias" do
    lines = Imports::GeminiAddressNormalizer.new(company: @company, api_key: "x").catalog_lines.split("\n")
    assert_includes lines, "#{@palermo.id}|Palermo"
    assert_includes lines, "#{@gerli_l.id}|Gerli|Lanús"
    assert_not lines.any? { |l| l.include?("Córdoba") }
  end

  test "solo acepta locality_id del catálogo devuelto por Gemini" do
    normalizer = Imports::GeminiAddressNormalizer.new(company: @company, api_key: "x")
    normalizer.define_singleton_method(:call_gemini_batch) do |_slice|
      {
        1 => { "row_number" => 1, "name" => "Bar", "street" => "Honduras", "locality_id" => @palermo_id },
        2 => { "row_number" => 2, "name" => "Kiosco", "street" => "Colón", "locality_id" => @cordoba_id }
      }
    end
    normalizer.instance_variable_set(:@palermo_id, @palermo.id)
    normalizer.instance_variable_set(:@cordoba_id, @cordoba.id)

    normalizer.normalize_rows([ @row1, @row2 ])

    assert_equal @palermo, @row1.reload.locality
    assert_nil @row2.reload.locality
  end

  test "usa partido y city en fallback determinístico de raw_data" do
    row_city = @import.rows.create!(company: @company, row_number: 3, raw_data: { "city" => "Lomas de Zamora" }, normalized_name: "Café", normalized_street: "Laprida")
    row_partido = @import.rows.create!(company: @company, row_number: 4, raw_data: { "partido" => "Palermo" }, normalized_name: "Resto", normalized_street: "Serrano")

    Imports::GeminiAddressNormalizer.new(company: @company, api_key: nil).normalize_rows([ row_city, row_partido ])

    assert_equal @lomas, row_city.reload.locality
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
