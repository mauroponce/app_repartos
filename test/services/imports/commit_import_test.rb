require "test_helper"
require "stringio"

class Imports::CommitImportTest < ActiveSupport::TestCase
  setup do
    @banfield = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Banfield", latitude: -34.7433, longitude: -58.3958)
    @company = Company.create!(name: "Import Test SA", province_name: "Buenos Aires")
    @admin = @company.users.create!(name: "Admin", email_address: "imp_admin@test.com", password: "password123", role: "admin")
  end

  test "water import applies initial balances and preserves active customer balance on reimport" do
    @company.update!(water_enabled: true, water_price_20l: 4500, water_price_12l: 3000)
    first = @company.customer_imports.create!(uploaded_by: @admin, status: "ready_for_review")
    first.rows.create!(company: @company, row_number: 2, normalized_external_code: "W-1",
      normalized_name: "Agua", normalized_street: "Mitre", locality: @banfield,
      water_initial_20l: 3, water_initial_12l: 2)
    Imports::CommitImport.new(first).call
    customer = @company.customers.find_by!(external_code: "W-1")
    assert_equal [ 3, 2 ], [ customer.water_balance_20l, customer.water_balance_12l ]

    Water::AdjustBalance.new(customer:, size_liters: 20, new_balance: 4,
      actor: @admin, reason: "Corrección posterior de envases").call
    second = @company.customer_imports.create!(uploaded_by: @admin, status: "ready_for_review")
    second.rows.create!(company: @company, row_number: 2, normalized_external_code: "W-1",
      normalized_name: "Agua", normalized_street: "Mitre", locality: @banfield,
      water_initial_20l: 9, water_initial_12l: 9)
    Imports::CommitImport.new(second).call
    assert_equal [ 4, 2 ], [ customer.reload.water_balance_20l, customer.water_balance_12l ]
    assert_equal 3, customer.water_container_movements.count
  end


  test "reimportación sin datos opcionales conserva fase, días, horario y domicilio" do
    customer = @company.customers.create!(name: "Casa", external_code: "001", street: "Mitre", street_number: "5", locality: @banfield,
      address_details: "Piso 2", notes: "Llamar", latitude: -34.74, longitude: -58.39, location_status: "confirmed", location_manually_confirmed: true)
    schedule = customer.customer_schedules.create!(company: @company, weekday: 3, interval_weeks: 2,
      starts_on: Date.new(2026, 1, 7), time_window_mode: "morning")
    batch = @company.customer_imports.create!(uploaded_by: @admin, status: "ready_for_review")
    row = batch.rows.create!(company: @company, row_number: 2, normalized_external_code: "001", normalized_name: "Casa", normalized_street: "Mitre", locality: @banfield,
      raw_data: { "Localidad" => "Banfield", "Días de entrega" => "", "Frecuencia" => "", "Franja horaria" => "" })
    Imports::AddressNormalizer.new(company: @company).normalize_rows([ row ])
    Imports::CommitImport.new(batch).call
    assert_equal [ 2, Date.new(2026, 1, 7), "morning", true ], schedule.reload.attributes.values_at("interval_weeks", "starts_on", "time_window_mode", "active")
    assert_equal [ "5", "Piso 2", "Llamar" ], customer.reload.attributes.values_at("street_number", "address_details", "notes")
    assert customer.location_manually_confirmed?
    assert_in_delta(-34.74, customer.latitude.to_f, 0.0001)
  end


  test "días explícitos sin frecuencia ni horario conservan los valores y no eliminan otros días" do
    customer = @company.customers.create!(name: "Casa", external_code: "001", street: "Mitre", locality: @banfield)
    monday = customer.customer_schedules.create!(company: @company, weekday: 1, interval_weeks: 2,
      starts_on: Date.new(2026, 1, 5), time_window_mode: "morning")
    wednesday = customer.customer_schedules.create!(company: @company, weekday: 3, interval_weeks: 2,
      starts_on: Date.new(2026, 1, 7), time_window_mode: "afternoon")
    batch = @company.customer_imports.create!(uploaded_by: @admin, status: "ready_for_review")
    row = batch.rows.create!(company: @company, row_number: 2, normalized_external_code: "001", normalized_name: "Casa", normalized_street: "Mitre", locality: @banfield,
      raw_data: { "Días de entrega" => "lunes" })
    Imports::AddressNormalizer.new(company: @company).normalize_rows([ row ])
    Imports::CommitImport.new(batch).call
    assert_equal [ 2, Date.new(2026, 1, 5), "morning", true ], monday.reload.attributes.values_at("interval_weeks", "starts_on", "time_window_mode", "active")
    assert_equal [ 2, Date.new(2026, 1, 7), "afternoon", true ], wednesday.reload.attributes.values_at("interval_weeks", "starts_on", "time_window_mode", "active")
  end

  test "lote pendiente del normalizador anterior exige una nueva revisión" do
    batch = @company.customer_imports.create!(uploaded_by: @admin, status: "ready_for_review")
    batch.rows.create!(company: @company, row_number: 2, normalized_name: "Casa", normalized_street: "Mitre", locality: @banfield,
      raw_data: { "_parsed" => { "weekdays" => [], "interval_weeks" => 1, "time_window_mode" => "any" } })
    error = assert_raises(ArgumentError) { Imports::CommitImport.new(batch).call }
    assert_match(/volvé a cargar/, error.message)
    assert_equal 0, @company.customers.count
  end


  test "código de otra empresa no vincula clientes y rechaza repartidor ajeno" do
    other = Company.create!(name: "Otra", province_name: "Buenos Aires")
    other_customer = other.customers.create!(name: "Otro", external_code: "001", street: "Mitre", locality: @banfield)
    driver = other.users.create!(name: "Ajeno", email_address: "ajeno-commit@test.com", password: "password123", role: "driver", active: true)
    batch = @company.customer_imports.create!(uploaded_by: @admin, status: "ready_for_review")
    row = batch.rows.create!(company: @company, row_number: 2, normalized_external_code: "001", normalized_name: "Casa", normalized_street: "Mitre", locality: @banfield,
      raw_data: { "_normalizer_version" => 1, "_parsed" => { "usual_driver_id" => driver.id } })
    assert_raises(ArgumentError) { Imports::CommitImport.new(batch).call }
    row.update!(raw_data: { "_normalizer_version" => 1, "_parsed" => {} })
    Imports::CommitImport.new(batch.reload).call
    assert_equal "Otro", other_customer.reload.name
    assert_equal "Casa", @company.customers.find_by!(external_code: "001").name
    assert_not_equal other_customer.id, row.reload.customer_id
  end

  test "nueva recurrencia quincenal necesita fecha y aplica su fase explícita" do
    batch = @company.customer_imports.create!(uploaded_by: @admin, status: "ready_for_review")
    row = batch.rows.create!(company: @company, row_number: 2, normalized_name: "Casa", normalized_street: "Mitre", locality: @banfield,
      raw_data: { "Días de entrega" => "miércoles", "Frecuencia" => "quincenal" })
    normalizer = Imports::AddressNormalizer.new(company: @company)
    normalizer.normalize_rows([ row ])
    assert_raises(ArgumentError) { Imports::CommitImport.new(batch).call }
    assert_equal 0, @company.customers.count
    row.update!(raw_data: row.raw_data.merge("Fecha próxima visita" => "2026-01-07"))
    normalizer.normalize_rows([ row ])
    Imports::CommitImport.new(batch.reload).call
    schedule = @company.customers.reload.sole.customer_schedules.sole
    assert schedule.occurs_on?(Date.new(2026, 1, 7))
    assert_not schedule.occurs_on?(Date.new(2026, 1, 14))
    assert schedule.occurs_on?(Date.new(2026, 1, 21))
  end

  test "errores en filas incluidas bloquean el lote y las excluidas no" do
    batch = @company.customer_imports.create!(uploaded_by: @admin, status: "ready_for_review")
    row = batch.rows.create!(company: @company, row_number: 2, normalized_name: "Casa", normalized_street: "Mitre", locality: @banfield,
      raw_data: { "Frecuencia" => "cada 12 días" })
    Imports::AddressNormalizer.new(company: @company).normalize_rows([ row ])
    assert_raises(ArgumentError) { Imports::CommitImport.new(batch).call }
    row.update!(excluded: true)
    Imports::CommitImport.new(batch.reload).call
    assert_empty @company.customers
  end

  test "parses CSV with semicolon or comma and commits while protecting manually confirmed coordinates" do
    existing = @company.customers.create!(
      name: "Almacén Don Pepe",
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
    assert_equal "C-001", parsed.first[:extracted][:external_code]

    import = @company.customer_imports.create!(uploaded_by: @admin, status: "ready_for_review")
    import.rows.create!(
      company: @company, row_number: 2,
      normalized_name: "Almacén Don Pepe",
      normalized_street: "Maipú", normalized_street_number: "380",
      locality: @banfield, latitude: -34.7000, longitude: -58.3000,
      location_status: "confirmed", manually_confirmed: false
    )
    import.rows.create!(
      company: @company, row_number: 3,
      normalized_name: "Kiosco Nuevo",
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

    created = @company.customers.find_by!(name: "Kiosco Nuevo")
    assert_equal "confirmed", created.location_status
    assert_equal false, created.location_manually_confirmed?
  end

  test "reimport by stable code updates renamed customer without creating another" do
    customer = @company.customers.create!(name: "Nombre viejo", street: "Maipú", street_number: "100",
      locality: @banfield, external_code: "EXT-7")
    import = @company.customer_imports.create!(uploaded_by: @admin, status: "ready_for_review")
    import.rows.create!(company: @company, row_number: 2, normalized_external_code: "EXT-7",
      normalized_name: "Nombre nuevo", normalized_street: "Mitre", normalized_street_number: "200", locality: @banfield)

    result = Imports::CommitImport.new(import).call
    assert_equal 1, result.updated_count
    assert_equal 1, @company.customers.count
    assert_equal "Nombre nuevo", customer.reload.name
    assert_equal "Mitre", customer.street
  end

  test "reimport by code preserves street number and pin when omitted" do
    customer = @company.customers.create!(name: "Sucursal", street: "Maipú", street_number: "100",
      locality: @banfield, external_code: "EXT-8", latitude: -34.74, longitude: -58.39,
      location_status: "confirmed", location_manually_confirmed: true)
    import = @company.customer_imports.create!(uploaded_by: @admin, status: "ready_for_review")
    import.rows.create!(company: @company, row_number: 2, normalized_external_code: "EXT-8",
      normalized_name: "Sucursal", normalized_street: "Maipú", locality: @banfield,
      location_status: "unlocated")

    Imports::CommitImport.new(import).call

    customer.reload
    assert_equal "100", customer.street_number
    assert_in_delta(-34.74, customer.latitude.to_f, 0.0001)
    assert_equal "confirmed", customer.location_status
    assert customer.location_manually_confirmed?
  end


  test "cambiar la calle sin altura no conserva la altura ni el pin anteriores" do
    customer = @company.customers.create!(name: "Casa", external_code: "D-1", street: "Mitre", street_number: "100", locality: @banfield,
      latitude: -34.74, longitude: -58.39, location_status: "confirmed", location_manually_confirmed: true)
    import = @company.customer_imports.create!(uploaded_by: @admin, status: "ready_for_review")
    import.rows.create!(company: @company, row_number: 2, normalized_external_code: "D-1", normalized_name: "Casa", normalized_street: "Alsina", locality: @banfield)
    Imports::CommitImport.new(import).call
    assert_nil customer.reload.street_number
    assert_nil customer.latitude
    assert_equal "unlocated", customer.location_status
  end

  test "s/n explícito elimina la altura anterior aunque la calle no cambie" do
    customer = @company.customers.create!(name: "Casa", external_code: "D-2", street: "Mitre", street_number: "100", locality: @banfield)
    import = @company.customer_imports.create!(uploaded_by: @admin, status: "ready_for_review")
    import.rows.create!(company: @company, row_number: 2, normalized_external_code: "D-2", normalized_name: "Casa", normalized_street: "Mitre", locality: @banfield,
      raw_data: { "Altura" => "s/n" })
    Imports::CommitImport.new(import).call
    assert_nil customer.reload.street_number
  end

  test "calle numerada con altura s/n se conserva en alta y reimportación" do
    [ "Ruta 3", "Calle 25" ].each_with_index do |street, index|
      batch = @company.customer_imports.create!(uploaded_by: @admin, status: "ready_for_review")
      row = batch.rows.create!(company: @company, row_number: index + 2, normalized_external_code: "N-#{index}",
        normalized_name: "Casa #{index}", normalized_street: street, locality: @banfield,
        raw_data: { "Calle" => street, "Altura" => "s/n", "Localidad" => "Banfield" })
      Imports::AddressNormalizer.new(company: @company).normalize_rows([ row ])
      Imports::CommitImport.new(batch).call
      customer = @company.customers.find_by!(external_code: "N-#{index}")
      assert_equal street, customer.street
      assert_nil customer.street_number
      customer.update!(street_number: "100")
      batch2 = @company.customer_imports.create!(uploaded_by: @admin, status: "ready_for_review")
      row2 = batch2.rows.create!(company: @company, row_number: index + 2, normalized_external_code: customer.external_code,
        normalized_name: customer.name, normalized_street: street, locality: @banfield,
        raw_data: { "Calle" => street, "Altura" => "s/n", "Localidad" => "Banfield" })
      Imports::AddressNormalizer.new(company: @company).normalize_rows([ row2 ])
      Imports::CommitImport.new(batch2).call
      assert_equal street, customer.reload.street
      assert_nil customer.street_number
    end
  end

  test "duplicate external codes in one import require explicit resolution" do
    import = @company.customer_imports.create!(uploaded_by: @admin, status: "ready_for_review")
    2.times do |index|
      import.rows.create!(company: @company, row_number: index + 2, normalized_external_code: "EXT-8",
        normalized_name: "Local #{index}", normalized_street: "Maipú", normalized_street_number: (10 + index).to_s,
        locality: @banfield)
    end

    assert_raises(Imports::CommitImport::AmbiguousIdentityError) { Imports::CommitImport.new(import).call }
    assert_equal 0, @company.customers.count
    assert_equal "ready_for_review", import.reload.status
  end

  test "same name and street with different number are separate delivery points" do
    @company.customers.create!(name: "Cadena", street: "Maipú", street_number: "10", locality: @banfield)
    import = @company.customer_imports.create!(uploaded_by: @admin, status: "ready_for_review")
    import.rows.create!(company: @company, row_number: 2, normalized_name: "Cadena", normalized_street: "Maipú",
      normalized_street_number: "20", locality: @banfield)
    assert_equal 1, Imports::CommitImport.new(import).call.created_count
    assert_equal 2, @company.customers.count
  end

  test "crea y actualiza CustomerSchedule activos, Repartidor habitual y protege location_manually_confirmed incluso frente a needs_review o unlocated" do
    driver = @company.users.create!(name: "Juan Reparto", email_address: "juan_rep@test.com", password: "password123", role: "driver", active: true)
    locked = @company.customers.create!(
      name: "Panadería La Espiga de Oro",
      street: "Av. Hipólito Yrigoyen",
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
        "_normalizer_version" => 1,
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
        "_normalizer_version" => 1,
        "_parsed" => {
          "weekdays" => [ 3 ],
          "interval_weeks" => 2,
          "next_visit" => "2026-01-07",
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
    assert_equal [ 1, 3, 4 ], locked.customer_schedules.where(active: true).order(:weekday).pluck(:weekday)
    assert_equal [ "morning", "morning" ], locked.customer_schedules.where(weekday: [ 1, 4 ]).order(:weekday).pluck(:time_window_mode)
    assert_equal locked.id, r1.reload.customer_id

    sol = @company.customers.find_by!(name: "Autoservicio El Sol")
    assert_equal true, sol.location_manually_confirmed?
    assert_equal sol.id, r2.reload.customer_id
    sched = sol.customer_schedules.where(active: true).sole
    assert_equal 3, sched.weekday
    assert_equal 2, sched.interval_weeks
    assert_equal "window", sched.time_window_mode
    assert_equal "08:00", sched.window_start.strftime("%H:%M")
    assert_equal "12:00", sched.window_end.strftime("%H:%M")
  end

  test "clears stale coordinates when row is unlocated and populates notes on existing customer" do
    existing = @company.customers.create!(
      name: "Verdulería Sol",
      street: "Maipú",
      street_number: "100",
      locality: @banfield,
      latitude: -34.7437,
      longitude: -58.3901,
      location_status: "confirmed",
      location_manually_confirmed: false
    )
    existing_without_notes = @company.customers.create!(
      name: "Otro Comercio",
      street: "Belgrano",
      street_number: "50",
      locality: @banfield,
      location_status: "unlocated"
    )

    import = @company.customer_imports.create!(uploaded_by: @admin, status: "ready_for_review")
    import.rows.create!(
      company: @company, row_number: 2,
      normalized_name: "Verdulería Sol",
      normalized_street: "Maipú",
      normalized_street_number: "100",
      locality: @banfield,
      location_status: "unlocated",
      raw_data: { "notes" => "Entregar por portón" }
    )
    import.rows.create!(
      company: @company, row_number: 3,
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
    assert_equal "confirmed", existing.location_status
    assert_equal "Entregar por portón", existing.notes

    existing_without_notes.reload
    assert_equal "Nota nueva", existing_without_notes.notes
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
