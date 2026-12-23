require "test_helper"

class Imports::AddressNormalizerTest < ActiveSupport::TestCase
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

  test "usa partido, city y parseo determinístico de recurrencia/Repartidor sin servicios externos" do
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

    Imports::AddressNormalizer.new(company: @company).normalize_rows([ row_city, row_partido ])

    row_city.reload
    assert_equal @lomas, row_city.locality
    assert_equal [ 2, 5 ], row_city.raw_data.dig("_parsed", "weekdays")
    assert_equal 1, row_city.raw_data.dig("_parsed", "interval_weeks")
    assert_equal "preferred", row_city.raw_data.dig("_parsed", "time_window_mode")
    assert_equal "09:30", row_city.raw_data.dig("_parsed", "preferred_time")
    assert_equal @driver_juan.id, row_city.raw_data.dig("_parsed", "usual_driver_id")
    assert_equal @palermo, row_partido.reload.locality
  end
  test "rechaza valores inválidos sin completar los campos ausentes" do
    @row1.update!(raw_data: { "Frecuencia" => "cada 12 días", "Días de entrega" => "Lunes y feriado", "Franja horaria" => "mañana o tarde" })
    Imports::AddressNormalizer.new(company: @company).normalize_rows([ @row1 ])
    data = @row1.reload.raw_data
    assert_equal 3, data.fetch("_validation_errors").size
    assert_empty data.fetch("_parsed")
  end


  test "señala una fecha de próxima visita que no coincide con los días" do
    @row1.update!(raw_data: { "Días de entrega" => "viernes", "Frecuencia" => "quincenal", "Fecha próxima visita" => "2026-01-07" })
    Imports::AddressNormalizer.new(company: @company).normalize_rows([ @row1 ])
    assert_match(/no coincide/, @row1.reload.raw_data.fetch("_validation_errors").join)
  end

  test "requiere resolución cuando hay repartidores con el mismo nombre normalizado" do
    @company.users.create!(name: "JUAN PEREZ", email_address: "juan2@import.test", password: "password123", role: "driver", active: true)
    @row1.update!(raw_data: { "Repartidor habitual" => "Juan Pérez" })
    Imports::AddressNormalizer.new(company: @company).normalize_rows([ @row1 ])
    assert_nil @row1.reload.raw_data.dig("_parsed", "usual_driver_id")
    assert_match(/ambiguo/, @row1.raw_data.fetch("_validation_errors").join)
  end

  test "acepta fecha explícita y conserva notas históricas" do
    @row1.update!(gemini_notes: "Nota histórica", raw_data: { "Fecha próxima visita" => "07/01/2026", "Frecuencia" => "quincenal", "Días de entrega" => "miércoles" })
    Imports::AddressNormalizer.new(company: @company).normalize_rows([ @row1 ])
    assert_equal "2026-01-07", @row1.reload.raw_data.dig("_parsed", "next_visit")
    assert_equal [ 3 ], @row1.raw_data.dig("_parsed", "weekdays")
    assert_equal "Nota histórica", @row1.gemini_notes
  end
  test "normaliza sin realizar consultas HTTP aunque exista una clave antigua" do
    original = ENV["GEMINI_API_KEY"]
    ENV["GEMINI_API_KEY"] = "clave-obsoleta"
    original_http_new = Net::HTTP.method(:new)
    Net::HTTP.define_singleton_method(:new) { |*| raise "No se deben hacer consultas HTTP" }
    Imports::AddressNormalizer.new(company: @company).normalize_rows([ @row1 ])
    assert_equal @palermo, @row1.reload.locality
  ensure
    ENV["GEMINI_API_KEY"] = original
    Net::HTTP.define_singleton_method(:new, original_http_new) if original_http_new
  end

  test "no reconoce repartidores de otra empresa" do
    other = Company.create!(name: "Otra empresa", province_name: "Buenos Aires")
    other.users.create!(name: "Carlos Ajeno", email_address: "ajeno@import.test", password: "password123", role: "driver", active: true)
    @row1.update!(raw_data: { "Repartidor habitual" => "Carlos Ajeno" })
    Imports::AddressNormalizer.new(company: @company).normalize_rows([ @row1 ])
    assert_nil @row1.reload.raw_data.dig("_parsed", "usual_driver_id")
    assert_match(/Repartidor/, @row1.raw_data.fetch("_validation_errors").join)
  end
end
