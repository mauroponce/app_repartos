require "test_helper"

class AccessAndPlanningFlowTest < ActionDispatch::IntegrationTest
  setup do
    @loc = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Lomas de Zamora", latitude: -34.7609, longitude: -58.4063)
    @super_admin = User.create!(name: "Super", email_address: "super@rutahoy.test", password: "password123", role: "super_admin")

    @company_a = Company.create!(name: "Empresa A", province_name: "Buenos Aires", depot_latitude: -34.76, depot_longitude: -58.40)
    @admin_a = @company_a.users.create!(name: "Admin A", email_address: "admin_a@rutahoy.test", password: "password123", role: "admin")
    @driver_a = @company_a.users.create!(name: "Repartidor A", email_address: "driver_a@rutahoy.test", password: "password123", role: "driver")

    @company_b = Company.create!(name: "Empresa B", province_name: "Buenos Aires")
    @customer_b = @company_b.customers.create!(name: "Cliente Secreto B", street: "Laprida", locality: @loc)
  end

  test "there is no public signup or company manifest" do
    get "/signup"
    assert_response :not_found

    get pwa_manifest_path
    assert_response :unauthorized

    get pwa_service_worker_path
    assert_response :success
    assert_includes response.body, "rutahoy-shell"

    get pwa_offline_shell_path
    assert_response :success
    assert_select "link[rel='manifest']", false
  end

  test "brand titles and driver manifest follow the authenticated company" do
    sign_in_as(@admin_a)
    get admin_planning_path
    assert_response :success
    assert_select "title", text: /Empresa A/
    assert_select ".moduleLine-brand .rh-brand-name", text: "Empresa A"

    get pwa_manifest_path
    assert_response :forbidden

    @company_a.update!(driver_app_short_name: "Aguas A")
    sign_in_as(@driver_a)
    get driver_today_path
    assert_response :success
    assert_select "title", text: "Repartidor · Empresa A"
    assert_select "meta[name='apple-mobile-web-app-title'][content='Aguas A']"
    get pwa_manifest_path
    assert_response :success
    manifest = JSON.parse(response.body)
    assert_equal "Empresa A", manifest.fetch("name")
    assert_equal "Aguas A", manifest.fetch("short_name")
    assert_equal driver_today_path(company_id: @company_a.id), manifest.fetch("id")
    assert_equal driver_today_path(company_id: @company_a.id), manifest.fetch("start_url")
    assert_equal "/repartidor/", manifest.fetch("scope")
    assert_equal "private, no-store", response.headers["Cache-Control"]
    refute_includes response.body, "Empresa B"

    get driver_today_path(company_id: @company_b.id)
    assert_response :not_found
  end

  test "super admin uploads and removes a company logo without exposing it to another company" do
    @company_a.update_columns(depot_street: "Laprida", depot_locality_id: @loc.id)
    image = Vips::Image.black(64, 64).new_from_image([ 20, 80, 170 ]).pngsave_buffer
    file = Tempfile.new([ "logo", ".png" ])
    file.binmode
    file.write(image)
    file.rewind

    sign_in_as(@super_admin)
    patch super_admin_company_path(@company_a), params: { company: { name: @company_a.name,
      logo: Rack::Test::UploadedFile.new(file.path, "image/png") } }
    assert_redirected_to super_admin_companies_path
    assert @company_a.reload.logo.attached?
    assert_match %r{\Acompany-logos/#{@company_a.id}/}, @company_a.logo.blob.key

    sign_in_as(@driver_a)
    logo_url = brand_logo_path(company_id: @company_a.id, size: :icon_192, v: @company_a.logo.blob.key)
    get logo_url
    assert_response :success
    assert_equal "private, no-store", response.headers["Cache-Control"]
    assert_equal "image/png", response.media_type
    assert_equal 192, Vips::Image.new_from_buffer(response.body, "").width
    get pwa_manifest_path(company_id: @company_a.id)
    icons = JSON.parse(response.body).fetch("icons")
    assert_equal 4, icons.size
    assert_equal 2, icons.count { |icon| icon.fetch("purpose") == "maskable" }
    assert icons.all? { |icon| icon.fetch("src").include?("v=") }
    get pwa_manifest_path(company_id: @company_b.id)
    assert_response :not_found
    get brand_logo_path(company_id: @company_a.id, size: :icon_192, v: "stale")
    assert_response :not_found

    @driver_b = @company_b.users.create!(name: "Repartidor B", email_address: "driver_b@rutahoy.test", password: "password123", role: "driver")
    sign_in_as(@driver_b)
    get logo_url
    assert_response :not_found
    get brand_logo_path(company_id: @company_b.id, size: :icon_192, v: @company_a.logo.blob.key)
    assert_response :not_found
    get pwa_manifest_path
    company_b_manifest = JSON.parse(response.body)
    assert_equal "Empresa B", company_b_manifest.fetch("name")
    assert_equal driver_today_path(company_id: @company_b.id), company_b_manifest.fetch("id")

    delete session_path
    get logo_url
    assert_redirected_to login_path

    patch super_admin_company_path(@company_a), params: { company: { name: "Intrusión" } }
    assert_equal "Empresa A", @company_a.reload.name

    sign_in_as(@super_admin)
    patch super_admin_company_path(@company_a), params: { company: { name: @company_a.name, remove_logo: "1" } }
    assert_redirected_to super_admin_companies_path
    refute @company_a.reload.logo.attached?
  ensure
    file&.close!
  end

  test "super admin rejects an invalid logo without changing company data" do
    file = Tempfile.new([ "logo", ".png" ])
    file.write("no es una imagen")
    file.rewind
    sign_in_as(@super_admin)
    patch super_admin_company_path(@company_a), params: { company: { name: "Otro nombre",
      logo: Rack::Test::UploadedFile.new(file.path, "image/png") } }
    assert_response :unprocessable_entity
    assert_equal "Empresa A", @company_a.reload.name
    refute @company_a.logo.attached?
  ensure
    file&.close!
  end

  test "replacing and removing a logo purges the previous files" do
    @company_a.update_columns(depot_street: "Laprida", depot_locality_id: @loc.id)
    files = [ [ 20, 80, 170 ], [ 170, 80, 20 ] ].map do |color|
      Tempfile.new([ "logo", ".png" ]).tap do |file|
        file.binmode
        file.write(Vips::Image.black(64, 64).new_from_image(color).pngsave_buffer)
        file.rewind
      end
    end
    sign_in_as(@super_admin)
    patch super_admin_company_path(@company_a), params: { company: { name: @company_a.name,
      logo: Rack::Test::UploadedFile.new(files.first.path, "image/png") } }
    first_blob = @company_a.reload.logo.blob
    assert first_blob.service.exist?(first_blob.key)

    perform_enqueued_jobs(only: ActiveStorage::PurgeJob) do
      patch super_admin_company_path(@company_a), params: { company: { name: @company_a.name,
        logo: Rack::Test::UploadedFile.new(files.last.path, "image/png") } }
    end
    assert_response :redirect
    refute_equal first_blob.id, @company_a.reload.logo.blob.id
    refute ActiveStorage::Blob.exists?(first_blob.id)
    refute first_blob.service.exist?(first_blob.key)

    second_blob = @company_a.logo.blob
    perform_enqueued_jobs(only: ActiveStorage::PurgeJob) do
      patch super_admin_company_path(@company_a), params: { company: { name: @company_a.name, remove_logo: "1" } }
    end
    refute @company_a.reload.logo.attached?
    refute ActiveStorage::Blob.exists?(second_blob.id)
    refute second_blob.service.exist?(second_blob.key)
  ensure
    files&.each(&:close!)
  end

  test "logo file validation rejects oversized and oversized dimensions" do
    files = [ Tempfile.new([ "large", ".png" ]), Tempfile.new([ "wide", ".png" ]) ]
    files.first.binmode
    files.first.write("x" * (Companies::LogoUpload::MAX_BYTES + 1))
    files.first.rewind
    files.last.binmode
    files.last.write(Vips::Image.black(4097, 1).new_from_image([ 20, 80, 170 ]).pngsave_buffer)
    files.last.rewind

    assert_equal "El logo debe pesar menos de 5 MB.", Companies::LogoUpload.validate(
      Rack::Test::UploadedFile.new(files.first.path, "image/png"))
    assert_equal "El logo debe medir entre 1 y 4096 píxeles por lado.", Companies::LogoUpload.validate(
      Rack::Test::UploadedFile.new(files.last.path, "image/png"))
  ensure
    files&.each(&:close!)
  end

  test "super_admin can create a new company and initial admin" do
    sign_in_as(@super_admin)
    assert_redirected_to super_admin_companies_path

    assert_difference -> { Company.count } => 1, -> { User.where(role: "admin").count } => 1 do
      post super_admin_companies_path, params: {
        company: { name: "Distribuidora Nueva", province_name: "Buenos Aires", depot_street: "Laprida", depot_locality_id: @loc.id },
        admin: { name: "Owner", email_address: "owner@nueva.test", password: "password123" }
      }
    end
    assert_redirected_to super_admin_companies_path
  end

  test "tenant isolation prevents admin A from accessing company B customer" do
    sign_in_as(@admin_a)
    get edit_admin_customer_path(@customer_b)
    assert_response :not_found
  end

  test "customer form preserves pending location until explicitly confirmed" do
    sign_in_as(@admin_a)

    get new_admin_customer_path, headers: { "Turbo-Frame" => "drawer" }
    assert_response :success
    assert_select "input[type='hidden'][name='customer[latitude]'][data-location-picker-target='lat']", count: 1
    assert_select "input[type='hidden'][name='customer[longitude]'][data-location-picker-target='lon']", count: 1
    assert_select "input[type='number'][name='customer[latitude]']", count: 0
    assert_select "input[type='number'][name='customer[longitude]']", count: 0
    assert_select "input[name='customer[location_manually_confirmed]']", count: 0

    customer = @company_a.customers.create!(
      name: "Almacén Revisar",
      street: "Boedo",
      street_number: "120",
      locality: @loc,
      latitude: -34.7650,
      longitude: -58.4010,
      location_status: "needs_review",
      location_manually_confirmed: false
    )

    get edit_admin_customer_path(customer)
    assert_response :success
    assert_select "input[type='hidden'][name='customer[latitude]']", count: 1
    assert_select "input[name='customer[location_manually_confirmed]']", count: 0

    patch admin_customer_path(customer), params: {
      customer: {
        name: "Almacén Revisar",
        street: "Boedo",
        street_number: "120",
        locality_id: @loc.id,
        latitude: -34.7650,
        longitude: -58.4010
      }
    }
    assert_redirected_to admin_customers_path
    customer.reload
    assert_equal "needs_review", customer.location_status
    assert_not customer.location_manually_confirmed?

    patch admin_customer_path(customer), params: { confirm_location: "1", customer: { latitude: -34.7650, longitude: -58.4010 } }
    assert_equal "confirmed", customer.reload.location_status
    assert customer.location_manually_confirmed?
    assert_not_nil customer.location_confirmed_at
  end

  test "la nueva dirección conserva sólo una ubicación confirmada para ella" do
    sign_in_as(@admin_a)
    customer = @company_a.customers.create!(name: "Ubicación", street: "Mitre", locality: @loc,
      latitude: -34.75, longitude: -58.4, location_status: "confirmed", location_manually_confirmed: true)
    patch admin_customer_path(customer), params: { confirm_location: "1", customer: { street: "Belgrano", latitude: -34.75, longitude: -58.4 } }
    assert_equal "confirmed", customer.reload.location_status
    assert_in_delta(-58.4, customer.longitude.to_f, 0.000001)
    patch admin_customer_path(customer), params: { confirm_location: "1", customer: { street: "San Martín", latitude: -34.75, longitude: -58.41 } }
    assert_equal "confirmed", customer.reload.location_status
    assert_in_delta(-58.41, customer.longitude.to_f, 0.000001)
    patch admin_customer_path(customer), params: { customer: { name: "Otro nombre" } }
    assert_equal "confirmed", customer.reload.location_status
    assert_in_delta(-58.41, customer.longitude.to_f, 0.000001)
    patch admin_customer_path(customer), params: { customer: { street: "Sarmiento" } }
    assert_nil customer.reload.coordinates
    assert_equal "unlocated", customer.location_status
  end

  test "customer form manages recurring per-day schedules and one-off visits" do
    sign_in_as(@admin_a)

    get new_admin_customer_path, headers: { "Turbo-Frame" => "drawer" }
    assert_response :success
    assert_includes response.body, "¿Cómo trabajás con este cliente?"
    assert_select "select[name='work_mode'] option", count: 2
    assert_select "select[name='work_mode'] option[value='visit']", text: "Visitas Recurrentes"
    assert_select "select[name='work_mode'] option[value='one_off']", text: "Solo visitas puntuales"
    assert_select "button.rh-weekday-btn[data-day]", count: 7
    assert_includes response.body, "Las preferencias son flexibles."

    # Rejects recurring mode when no days are selected
    post admin_customers_path, params: {
      work_mode: "visit",
      schedule_weekdays: [ "" ],
      customer: { name: "Sin Días", street: "Alsina", street_number: "100", locality_id: @loc.id }
    }
    assert_response :unprocessable_entity
    assert_includes response.body, "Elegí al menos un día de visita."

    # Creates customer with distinct per-day schedules (Monday morning, Tuesday window)
    post admin_customers_path, params: {
      work_mode: "visit",
      schedule_weekdays: [ "", "1", "2" ],
      schedule_rules: {
        "1" => { time_window_mode: "morning" },
        "2" => { time_window_mode: "window", window_start: "09:00", window_end: "12:30" }
      },
      customer: { name: "Kiosco Dos Días", street: "Alsina", street_number: "420", locality_id: @loc.id }
    }
    assert_redirected_to admin_customers_path

    created = @company_a.customers.find_by!(name: "Kiosco Dos Días")
    active_scheds = created.customer_schedules.active.order(:weekday)
    assert_equal [ 1, 2 ], active_scheds.map(&:weekday)
    assert_equal "morning", active_scheds.first.time_window_mode
    assert_equal "window", active_scheds.second.time_window_mode
    assert_equal "09:00", active_scheds.second.window_start.strftime("%H:%M")
    assert_equal "12:30", active_scheds.second.window_end.strftime("%H:%M")

    get admin_customers_path
    assert_response :success
    assert_includes response.body, "Lun y Mar"

    # Editing the customer preselects both days and switches cleanly to one_off
    get edit_admin_customer_path(created)
    assert_response :success
    assert_select "button.rh-weekday-btn[data-day='1'][aria-pressed='true']", count: 1
    assert_select "button.rh-weekday-btn[data-day='2'][aria-pressed='true']", count: 1

    patch admin_customer_path(created), params: {
      work_mode: "one_off",
      schedule_weekdays: [ "" ],
      customer: {
        name: "Kiosco Dos Días",
        street: "Alsina",
        street_number: "420",
        locality_id: @loc.id,
        time_window_mode: "preferred",
        preferred_time: "11:15"
      }
    }
    assert_redirected_to admin_customers_path

    created.reload
    assert_empty created.customer_schedules.active
    assert_equal "preferred", created.time_window_mode
    assert_equal "11:15", created.preferred_time.strftime("%H:%M")
  end

  test "end-to-end planning, publish, and driver PWA offline sync" do
    vehicle = @company_a.vehicles.create!(name: "Utilitario A", license_plate: "AA123BB")
    @driver_a.update!(usual_vehicle: vehicle)
    sign_in_as(@admin_a)
    post admin_customers_path, params: {
      customer: {
        name: "Mercado Sur",
        street: "Av. Meeks",
        street_number: "500",
        locality_id: @loc.id,
        latitude: -34.7701,
        longitude: -58.4002,
        usual_driver_id: @driver_a.id
      },
      confirm_location: "1",
      schedule_weekdays: [ Date.current.cwday.to_s ],
      schedule_interval_weeks: "1",
      schedule_starts_on: Date.current.iso8601
    }
    assert_redirected_to admin_customers_path
    created_customer = @company_a.customers.find_by!(name: "Mercado Sur")
    assert_equal "confirmed", created_customer.location_status
    assert created_customer.location_manually_confirmed?

    # Planificar y auto-armar rutas del día
    post admin_auto_plan_path(date: Date.current.iso8601)
    assert_response :redirect
    route = @company_a.delivery_routes.for_date(Date.current).last
    assert_not_nil route
    assert_equal @driver_a.id, route.driver_id

    # La ruta válida queda disponible sin publicación administrativa.
    assert_equal "published", route.reload.status

    # Repartidor inicia sesión, descarga su JSON y cierra la parada
    delete session_path
    sign_in_as(@driver_a)

    get driver_today_path(format: :json)
    assert_response :success
    json = JSON.parse(response.body)
    assert_equal 1, json["routes"].size
    stop_id = json["routes"].first["stops"].first["id"]

    post driver_sync_operations_path, params: {
      operation_id: SecureRandom.uuid,
      action_type: "close_stop",
      client_recorded_at: Time.current.iso8601,
      payload: { stop_id: stop_id, status: "delivered", collected_amount: 15000, payment_method: "cash",
        collection_exception_confirmed: true, collection_exception_reason: "Cobro de deuda anterior" }
    }, as: :json
    assert_response :success
    assert_equal "delivered", Stop.find(stop_id).status
    assert_equal "completed", route.reload.status
  end

  test "customers show and filter recurring schedules and old URL redirects" do
    customer = @company_a.customers.create!(name: "Panadería Central", street: "Meeks", street_number: "120", locality: @loc)
    customer.customer_schedules.create!(company: @company_a, weekday: 1, interval_weeks: 1)
    customer.customer_schedules.create!(company: @company_a, weekday: 4, interval_weeks: 2, usual_driver: @driver_a, usual_order: 3)
    other = @company_a.customers.create!(name: "Cliente puntual", street: "Meeks", locality: @loc)
    other.customer_schedules.create!(company: @company_a, weekday: 2, interval_weeks: 1, active: false)

    sign_in_as(@admin_a)
    get "/admin/recurrentes"
    assert_redirected_to admin_customers_path
    get admin_customers_path(recurrence: "with")
    assert_response :success
    assert_includes response.body, "Panadería Central"
    assert_includes response.body, "quincenal"
    assert_includes response.body, "Repartidor A"
    assert_not_includes response.body, "Orden 3"
    assert_includes response.body, "Próx."
    assert_not_includes response.body, "Cliente puntual"
    assert_select "a[href='/admin/recurrentes']", count: 0
    get admin_customers_path(recurrence: "without")
    assert_includes response.body, "Cliente puntual"
    assert_not_includes response.body, "Panadería Central"
  end

  test "editing customer preserves per-day recurrence and updates its next visit" do
    customer = @company_a.customers.create!(name: "Comercio", street: "Meeks", locality: @loc)
    monday = Date.current.next_occurring(:monday)
    first = customer.customer_schedules.create!(company: @company_a, weekday: 1, interval_weeks: 2, starts_on: monday, usual_driver: @driver_a, usual_order: 3)
    second = customer.customer_schedules.create!(company: @company_a, weekday: 4, interval_weeks: 1)
    sign_in_as(@admin_a)
    get edit_admin_customer_path(customer)
    assert_response :success
    assert_select "select[name='schedule_rules[1][interval_weeks]'] option[selected][value='2']"
    patch admin_customer_path(customer), params: {
      customer: { name: customer.name, street: customer.street, locality_id: @loc.id },
      work_mode: "visit", schedule_weekdays: [ "1", "4" ],
      schedule_rules: {
        "1" => { interval_weeks: "2", usual_driver_id: @driver_a.id, usual_order: "3", next_visit: (monday + 14.days).iso8601, time_window_mode: "any" },
        "4" => { interval_weeks: "1", usual_driver_id: "", usual_order: "", time_window_mode: "any" }
      }
    }
    assert_redirected_to admin_customers_path
    assert_equal monday + 14.days, first.reload.starts_on
    assert_equal @driver_a.id, first.usual_driver_id
    assert_equal 3, first.usual_order
    assert_equal 1, second.reload.interval_weeks
  end

  test "tracking and history pages render active routes using scheduled_date and vehicle display_name" do
    vehicle = @company_a.vehicles.create!(name: "Kangoo", license_plate: "AB123CD", vehicle_type: "van")
    customer = @company_a.customers.create!(name: "Almacén Sur", street: "Laprida", street_number: "300", locality: @loc)

    today_route = @company_a.delivery_routes.create!(scheduled_date: Date.current, driver: @driver_a, vehicle: vehicle, status: "published")
    @company_a.stops.create!(scheduled_date: Date.current, delivery_route: today_route, customer: customer, status: "delivered")

    past_route = @company_a.delivery_routes.create!(scheduled_date: Date.current - 1.day, driver: @driver_a, vehicle: vehicle, status: "completed")
    @company_a.stops.create!(scheduled_date: Date.current - 1.day, delivery_route: past_route, customer: customer, status: "delivered")

    sign_in_as(@admin_a)

    get admin_tracking_path
    assert_response :see_other
    follow_redirect!
    assert_response :success
    assert_includes response.body, "Repartidor A"
    assert_includes response.body, "Almacén Sur"
    assert_includes response.body, "1 de 1"

    get admin_reports_path
    assert_response :success
    assert_includes response.body, "Repartidor A"
    assert_includes response.body, "Kangoo · AB123CD"
  end

  private

  def sign_in_as(user)
    post session_path, params: { email_address: user.email_address, password: "password123" }
  end
end
