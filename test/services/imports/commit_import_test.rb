require "test_helper"
require "stringio"

class Imports::CommitImportTest < ActiveSupport::TestCase
  setup do
    @banfield = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Banfield", latitude: -34.7433, longitude: -58.3958)
    @company = Company.create!(name: "Import Test SA", province_name: "Buenos Aires")
    @admin = @company.users.create!(name: "Admin", email_address: "imp_admin@test.com", password: "password123", role: "admin")
  end

  test "parses CSV with semicolon or comma and commits while protecting manually confirmed coordinates" do
    existing = @company.customers.create!(
      name: "Almacén Don Pepe",
      code: "C-001",
      street: "Maipú",
      street_number: "380",
      locality: @banfield,
      latitude: -34.7437,
      longitude: -58.3901,
      location_status: "confirmed",
      location_manually_confirmed: true
    )

    csv = "codigo;nombre;calle;localidad;telefono\nC-001;Almacén Don Pepe;Maipú 380;Banfield;1144445555\nC-002;Kiosco Nuevo;Alsina 420;Banfield;1155556666\n"
    parsed = Imports::ParseSpreadsheet.new(io: StringIO.new(csv), filename: "padron.csv").call
    assert_equal 2, parsed.size
    assert_equal "Maipú", parsed.first[:extracted][:street]
    assert_equal "380", parsed.first[:extracted][:street_number]

    import = @company.customer_imports.create!(uploaded_by: @admin, status: "ready_for_review")
    import.rows.create!(
      company: @company, row_number: 2,
      normalized_code: "C-001", normalized_name: "Almacén Don Pepe",
      normalized_street: "Maipú", normalized_street_number: "380",
      locality: @banfield, latitude: -34.7000, longitude: -58.3000,
      location_status: "confirmed", manually_confirmed: false
    )
    import.rows.create!(
      company: @company, row_number: 3,
      normalized_code: "C-002", normalized_name: "Kiosco Nuevo",
      normalized_street: "Alsina", normalized_street_number: "420",
      locality: @banfield, latitude: -34.7496, longitude: -58.3962,
      location_status: "confirmed", manually_confirmed: false
    )

    result = Imports::CommitImport.new(import).call
    assert_equal 1, result.created_count
    assert_equal 1, result.updated_count
    assert_equal 1, result.protected_locations_count

    existing.reload
    assert_in_delta(-34.7437, existing.latitude.to_f, 0.0001)
    assert_in_delta(-58.3901, existing.longitude.to_f, 0.0001)
    assert_equal "confirmed", existing.location_status
    assert existing.location_manually_confirmed?

    created = @company.customers.find_by!(code: "C-002")
    assert_equal "confirmed", created.location_status
    assert_equal false, created.location_manually_confirmed?
  end

  test "crea y actualiza CustomerSchedule activos, Repartidor habitual y protege location_manually_confirmed incluso frente a needs_review o unlocated" do
    driver = @company.users.create!(name: "Juan Reparto", email_address: "juan_rep@test.com", password: "password123", role: "driver", active: true)
    locked = @company.customers.create!(
      name: "Panadería La Espiga",
      code: "C-001",
      street: "Yrigoyen",
      street_number: "8420",
      locality: @banfield,
      latitude: -34.7601234,
      longitude: -58.4012345,
      location_status: "confirmed",
      location_manually_confirmed: true
    )
    locked.customer_schedules.create!(company: @company, weekday: 3, interval_weeks: 1, starts_on: Date.current, active: true)

    import = @company.customer_imports.create!(uploaded_by: @admin, status: "ready_for_review")
    r1 = import.rows.create!(
      company: @company,
      row_number: 2,
      normalized_code: "C-001",
      normalized_name: "Panadería La Espiga de Oro",
      normalized_street: "Av. Hipólito Yrigoyen",
      normalized_street_number: "8420",
      locality: @banfield,
      latitude: -34.9999999,
      longitude: -58.9999999,
      location_status: "needs_review",
      manually_confirmed: false,
      raw_data: {
        "Codigo" => "C-001",
        "_parsed" => {
          "weekdays" => [ 1, 4 ],
          "interval_weeks" => 1,
          "time_window_mode" => "morning",
          "default_packages_count" => 12,
          "notes" => "Timbre costado",
          "usual_driver_id" => driver.id
        }
      }
    )
    r2 = import.rows.create!(
      company: @company,
      row_number: 3,
      normalized_code: "C-003",
      normalized_name: "Autoservicio El Sol",
      normalized_street: "Av. Meeks",
      normalized_street_number: "1250",
      locality: @banfield,
      latitude: -34.7755000,
      longitude: -58.3988000,
      location_status: "confirmed",
      manually_confirmed: true,
      raw_data: {
        "Codigo" => "C-003",
        "_parsed" => {
          "weekdays" => [ 3 ],
          "interval_weeks" => 2,
          "time_window_mode" => "window",
          "window_start" => "08:00",
          "window_end" => "12:00",
          "default_packages_count" => 20,
          "usual_driver_id" => driver.id
        }
      }
    )

    result = Imports::CommitImport.new(import).call
    assert_equal 1, result.created_count
    assert_equal 1, result.updated_count
    assert_equal 1, result.protected_locations_count

    import.reload
    assert_equal "completed", import.status
    assert_not_nil import.completed_at

    locked.reload
    assert_equal "Panadería La Espiga de Oro", locked.name
    assert_equal driver.id, locked.usual_driver_id
    assert_equal 12, locked.default_packages_count
    assert_equal "Timbre costado", locked.notes
    # Coordenadas y estado manual intactos
    assert_in_delta(-34.7601234, locked.latitude.to_f, 0.000001)
    assert_in_delta(-58.4012345, locked.longitude.to_f, 0.000001)
    assert_equal "confirmed", locked.location_status
    assert_equal true, locked.location_manually_confirmed?
    assert_equal [ 1, 4 ], locked.customer_schedules.where(active: true).order(:weekday).pluck(:weekday)
    assert_equal [ "morning", "morning" ], locked.customer_schedules.where(active: true).pluck(:time_window_mode)
    assert_equal locked.id, r1.reload.customer_id

    sol = @company.customers.find_by!(code: "C-003")
    assert_equal true, sol.location_manually_confirmed?
    assert_equal sol.id, r2.reload.customer_id
    sched = sol.customer_schedules.where(active: true).sole
    assert_equal 3, sched.weekday
    assert_equal 2, sched.interval_weeks
    assert_equal "window", sched.time_window_mode
    assert_equal "08:00", sched.window_start.strftime("%H:%M")
    assert_equal "12:00", sched.window_end.strftime("%H:%M")
  end

  test "clears stale coordinates when address changes and row is unlocated, updates code, and populates notes" do
    existing = @company.customers.create!(
      code: "V-010",
      name: "Verdulería Sol",
      street: "Maipú",
      street_number: "100",
      locality: @banfield,
      latitude: -34.7437,
      longitude: -58.3901,
      location_status: "confirmed",
      location_manually_confirmed: false
    )
    existing_without_code = @company.customers.create!(
      name: "Otro Comercio",
      street: "Belgrano",
      street_number: "50",
      locality: @banfield,
      location_status: "unlocated"
    )

    import = @company.customer_imports.create!(uploaded_by: @admin, status: "ready_for_review")
    import.rows.create!(
      company: @company, row_number: 2,
      normalized_code: "V-010",
      normalized_name: "Verdulería Sol",
      normalized_street: "Alsina",
      normalized_street_number: "999",
      locality: @banfield,
      location_status: "unlocated",
      raw_data: { "notes" => "Entregar por portón" }
    )
    import.rows.create!(
      company: @company, row_number: 3,
      normalized_code: "V-020",
      normalized_name: "Otro Comercio",
      normalized_street: "Belgrano",
      normalized_street_number: "50",
      locality: @banfield,
      location_status: "unlocated",
      raw_data: { "notes" => "Nota nueva" }
    )

    result = Imports::CommitImport.new(import).call
    assert_equal 0, result.created_count
    assert_equal 2, result.updated_count

    existing.reload
    assert_equal "V-010", existing.code
    assert_equal "unlocated", existing.location_status
    assert_nil existing.latitude
    assert_nil existing.longitude
    assert_equal "Entregar por portón", existing.notes

    existing_without_code.reload
    assert_equal "V-020", existing_without_code.code
    assert_equal "Nota nueva", existing_without_code.notes
  end

  test "raises InvalidStatusError when import is already completed" do
    import = @company.customer_imports.create!(uploaded_by: @admin, status: "completed")
    assert_raises(Imports::CommitImport::InvalidStatusError) do
      Imports::CommitImport.new(import).call
    end
  end

  test "parses XLSX discovering first worksheet dynamically and stripping trailing .0 from numeric cells" do
    buffer = Zip::OutputStream.write_buffer do |zip|
      zip.put_next_entry("xl/workbook.xml")
      zip.write(<<~XML)
        <?xml version="1.0" encoding="UTF-8"?>
        <workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
          <sheets>
            <sheet name="Clientes" sheetId="1" r:id="rId9"/>
          </sheets>
        </workbook>
      XML

      zip.put_next_entry("xl/_rels/workbook.xml.rels")
      zip.write(<<~XML)
        <?xml version="1.0" encoding="UTF-8"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
          <Relationship Id="rId9" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet2.xml"/>
        </Relationships>
      XML

      zip.put_next_entry("xl/worksheets/sheet2.xml")
      zip.write(<<~XML)
        <?xml version="1.0" encoding="UTF-8"?>
        <worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
          <sheetData>
            <row r="1">
              <c r="A1" t="inlineStr"><is><t>nombre</t></is></c>
              <c r="B1" t="inlineStr"><is><t>calle</t></is></c>
              <c r="C1" t="inlineStr"><is><t>altura</t></is></c>
            </row>
            <row r="2">
              <c r="A2" t="inlineStr"><is><t>Panadería Central</t></is></c>
              <c r="B2" t="inlineStr"><is><t>Maipú</t></is></c>
              <c r="C2"><v>1234.0</v></c>
            </row>
          </sheetData>
        </worksheet>
      XML
    end

    parsed = Imports::ParseSpreadsheet.new(io: StringIO.new(buffer.string), filename: "clientes.xlsx").call
    assert_equal 1, parsed.size
    assert_equal "Panadería Central", parsed.first[:extracted][:name]
    assert_equal "1234", parsed.first[:extracted][:street_number]
  end
end
