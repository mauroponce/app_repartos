require "test_helper"

class CustomerImportsFlowTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  SAMPLE_XLSX_PATH = Rails.root.join("docs/samples/clientes_importacion_rutahoy.xlsx")

  setup do
    [
      [ "201", "Lomas de Zamora", -34.7609, -58.4063 ],
      [ "202", "Adrogué", -34.7987, -58.3971 ],
      [ "203", "Temperley", -34.7773, -58.3974 ],
      [ "204", "Banfield", -34.7433, -58.3958 ],
      [ "205", "Villa Fiorito", -34.7111, -58.4397 ],
      [ "206", "Rafael Calzada", -34.7879, -58.3522 ],
      [ "207", "Burzaco", -34.8244, -58.3924 ]
    ].each do |gid, name, lat, lon|
      Locality.create!(
        georef_id: gid,
        province_code: "AR-B",
        province_name: "Buenos Aires",
        department_name: "Zona Sur",
        name: name,
        latitude: lat,
        longitude: lon
      )
    end

    @company = Company.create!(name: "Panificados del Sur", province_name: "Buenos Aires")
    @admin = @company.users.create!(
      name: "Admin Sur",
      email_address: "admin_flow@rutahoy.test",
      password: "password123",
      role: "admin"
    )
    @juan = @company.users.create!(name: "Juan", email_address: "juan_flow@rutahoy.test", password: "password123", role: "driver", active: true)
    @carlos = @company.users.create!(name: "Carlos", email_address: "carlos_flow@rutahoy.test", password: "password123", role: "driver", active: true)
    @pedro = @company.users.create!(name: "Pedro", email_address: "pedro_flow@rutahoy.test", password: "password123", role: "driver", active: true)

    post session_path, params: { email_address: @admin.email_address, password: "password123" }
    assert_response :redirect
  end

  test "una ubicación encontrada en la revisión conserva su origen automático" do
    locality = Locality.find_by!(name: "Banfield")
    import = @company.customer_imports.create!(uploaded_by: @admin, status: "ready_for_review")
    row = import.rows.create!(company: @company, row_number: 2, normalized_name: "Casa",
      normalized_street: "Mitre", normalized_street_number: "100", locality: locality)
    candidate = Geocoding::LocationiqClient::Candidate.new(latitude: -34.744, longitude: -58.395,
      location_status: "confirmed", precision: "house_number")
    token = Geocoding::LocationToken.issue(candidate: candidate, street: "Mitre", street_number: "100",
      locality_id: locality.id, company_id: @company.id)
    delete session_path
    super_admin = User.create!(name: "Soporte", email_address: "import-token-super@test.com",
      password: "password123", role: "super_admin")
    post session_path, params: { email_address: super_admin.email_address, password: "password123" }
    post impersonate_super_admin_company_path(@company), params: { reason: "Revisión de ubicación", destination: "customer_imports" }

    patch update_row_admin_customer_import_path(import, row_id: row.id), params: {
      geocoded_location_token: token,
      customer_import_row: { normalized_street: "Mitre", normalized_street_number: "100",
        locality_id: locality.id, latitude: "-34.744", longitude: "-58.395" }
    }

    assert_redirected_to admin_customer_import_path(import)
    assert_equal "confirmed", row.reload.location_status
    assert_not row.manually_confirmed?
    assert_equal [ -34.744, -58.395 ], [ row.latitude.to_f, row.longitude.to_f ]
  end

  test "flujo completo: subida .xlsx, creación de filas, job encolado, edición MapLibre/exclusión y commit protegiendo ubicación manual" do
    lomas = Locality.find_by!(name: "Lomas de Zamora")
    locked_customer = @company.customers.create!(
      name: "Panadería La Espiga de Oro",
      external_code: "C-001",
      street: "Av. Hipólito Yrigoyen",
      street_number: "8420",
      locality: lomas,
      latitude: -34.7600001,
      longitude: -58.4000001,
      location_status: "confirmed",
      location_manually_confirmed: true
    )

    get admin_customers_path
    assert_response :success
    assert_select "a[href='#{new_admin_customer_import_path}']", count: 0
    delete session_path
    super_admin = User.create!(name: "Operador", email_address: "import-flow-super@test.com", password: "password123", role: "super_admin")
    post session_path, params: { email_address: super_admin.email_address, password: "password123" }
    post impersonate_super_admin_company_path(@company), params: { reason: "Importación asistida", destination: "customer_imports" }
    assert_redirected_to admin_customer_imports_path

    uploaded_file = Rack::Test::UploadedFile.new(
      SAMPLE_XLSX_PATH,
      "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
      true
    )

    assert_enqueued_with(job: CustomerImportProcessJob) do
      post admin_customer_imports_path, params: { customer_import: { source_file: uploaded_file } }
    end

    import = @company.customer_imports.order(:id).last
    assert_not_nil import
    assert_redirected_to admin_customer_import_path(import)
    assert import.source_file.attached?
    assert_equal "pending", import.status
    assert_equal 15, import.total_rows
    assert_equal 15, import.rows.count
    assert_equal "Panadería La Espiga de Oro", import.rows.find_by!(row_number: 2).raw_data["Nombre / Razon Social"]

    # El archivo histórico no trae fecha de ciclo; se incorpora explícitamente para este ensayo.
    import.rows.each do |row|
      next unless row.raw_data["Frecuencia"] == "Quincenal"

      day = Locality.normalize_text(row.raw_data["Dias de Entrega"])
      date = { "miercoles" => "2026-01-07", "viernes" => "2026-01-09", "martes" => "2026-01-06" }.fetch(day)
      row.update!(raw_data: row.raw_data.merge("Fecha próxima visita" => date))
    end

    # Ejecuta el job con cliente LocationIQ stubbeado
    fake_client = Object.new
    fake_client.define_singleton_method(:configured?) { true }
    fake_client.define_singleton_method(:forward_geocode) do |street:, street_number:, locality:, province_name:, limit: 1|
      if street_number.present?
        [
          Geocoding::LocationiqClient::Candidate.new(
            display_name: "#{street} #{street_number}, #{locality.name}",
            latitude: -34.7700000,
            longitude: -58.3900000,
            location_status: "confirmed",
            match_detail: "Coincidencia exacta de calle y altura"
          )
        ]
      else
        [
          Geocoding::LocationiqClient::Candidate.new(
            display_name: "#{street}, #{locality.name}",
            latitude: -34.7150000,
            longitude: -58.4400000,
            location_status: "needs_review",
            match_detail: "Coincidencia aproximada (revisar altura/pin)"
          )
        ]
      end
    end

    normalizer = Imports::AddressNormalizer.new(company: @company)
    # Resuelve "adroge" -> "Adrogué" y "Lomas" -> "Lomas de Zamora" con el catálogo local
    CustomerImportProcessJob.perform_now(import.id, locationiq_client: fake_client, normalizer: normalizer)

    import.reload
    assert_equal "ready_for_review", import.status

    get admin_customer_import_path(import, location_status: "needs_review")
    assert_response :success

    # Ajustar pin manual en MapLibre para C-010 ("Camino Negro y Recondo", needs_review -> confirmed manual)
    fiorito_row = import.rows.find { |r| r.raw_data["Codigo"] == "C-010" }
    patch update_row_admin_customer_import_path(import, row_id: fiorito_row.id), params: {
      confirm_location: "1",
      customer_import_row: {
        normalized_street: fiorito_row.normalized_street,
        locality_id: fiorito_row.locality_id,
        latitude: "-34.7112345",
        longitude: "-58.4398765",
        excluded: "0"
      }
    }
    assert_redirected_to admin_customer_import_path(import)
    fiorito_row.reload
    assert_equal "confirmed", fiorito_row.location_status
    assert_equal true, fiorito_row.manually_confirmed?

    # Excluir C-013 ("Calle Falsa s/n")
    excluded_row = import.rows.find { |r| r.raw_data["Codigo"] == "C-013" }
    patch update_row_admin_customer_import_path(import, row_id: excluded_row.id), params: {
      customer_import_row: { excluded: "1" }
    }
    assert_equal true, excluded_row.reload.excluded?

    # Corregir localidad de filas con typo ("adroge", "Lomas") en revisión
    adrogue = Locality.find_by!(name: "Adrogué")
    import.rows.where(locality_id: nil).find_each do |unloc_row|
      target_loc = unloc_row.raw_data["Localidad"].to_s.downcase.include?("adrog") ? adrogue : lomas
      patch update_row_admin_customer_import_path(import, row_id: unloc_row.id), params: {
        confirm_location: "1",
        customer_import_row: {
          locality_id: target_loc.id,
          latitude: target_loc.latitude,
          longitude: target_loc.longitude
        }
      }
    end

    # Confirmar importación final
    post commit_admin_customer_import_path(import)
    assert_redirected_to admin_customers_path

    import.reload
    assert_equal "completed", import.status
    assert_not_nil import.completed_at

    # 15 filas - 1 excluida = 14 clientes activos en la empresa
    assert_equal 14, @company.customers.count
    assert_nil @company.customers.find_by(name: excluded_row.normalized_name)

    # Regla crítica: C-001 conserva exactamente sus coordenadas manuales previas
    locked_customer.reload
    assert_in_delta(-34.7600001, locked_customer.latitude.to_f, 0.0000001)
    assert_in_delta(-58.4000001, locked_customer.longitude.to_f, 0.0000001)
    assert_equal "confirmed", locked_customer.location_status
    assert_equal true, locked_customer.location_manually_confirmed?
    assert_equal [ 1, 4 ], locked_customer.customer_schedules.where(active: true).order(:weekday).pluck(:weekday)
    assert_equal @juan.id, locked_customer.usual_driver_id

    # C-010 quedó confirmado manualmente desde MapLibre
    c010 = @company.customers.find_by!(name: fiorito_row.normalized_name)
    assert_equal true, c010.location_manually_confirmed?
    assert_in_delta(-34.7112345, c010.latitude.to_f, 0.000001)
    assert_equal @carlos.id, c010.usual_driver_id
    assert_equal fiorito_row.reload.customer_id, c010.id
  end
end
