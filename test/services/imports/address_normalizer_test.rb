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
end
