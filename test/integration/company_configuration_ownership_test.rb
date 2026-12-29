require "test_helper"

class CompanyConfigurationOwnershipTest < ActionDispatch::IntegrationTest
  setup do
    @locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Lomas")
    @super_admin = User.create!(name: "Soporte", email_address: "config-super@test.com", password: "Password123!", role: "super_admin")
    @company = Company.create!(name: "Agua", province_name: "Buenos Aires", business_type: "water_delivery",
      depot_street: "Mitre", depot_locality: @locality, depot_latitude: -34.7, depot_longitude: -58.4,
      depot_location_confirmed: true, water_price_20l: 1000, water_price_12l: 800)
    @admin = @company.users.create!(name: "Admin", email_address: "config-admin@test.com", password: "Password123!", role: "admin")
  end

  test "admin no puede cambiar operaciones ni programación por PATCH directo" do
    sign_in(@admin)
    patch admin_settings_path, params: { company: {
      name: "Agua Sur", driver_orders_enabled: "1", commercial_suggestions_enabled: "1",
      commercial_min_purchases: 8, load_control_mode: "strict", default_service_minutes: 30,
      report_email_hour: 4, report_email_days: [ 2 ] } }
    assert_redirected_to admin_settings_path
    @company.reload
    assert_equal "Agua Sur", @company.name
    assert_not @company.driver_orders_enabled?
    assert_not @company.commercial_suggestions_enabled?
    assert_equal 4, @company.commercial_min_purchases
    assert_equal "off", @company.load_control_mode
    assert_equal 5, @company.default_service_minutes
    assert_equal 19, @company.report_email_hour
    assert_equal [ 1, 2, 3, 4, 5, 6, 7 ], @company.report_email_days
  end

  test "soporte impersonado conserva los permisos de admin y el aislamiento de empresa" do
    other = Company.create!(name: "Otra", province_name: "Buenos Aires", business_type: "water_delivery",
      water_price_20l: 1000, water_price_12l: 800)
    sign_in(@super_admin)
    post impersonate_super_admin_company_path(@company), params: { reason: "Revisión de configuración" }
    assert_redirected_to admin_planning_path
    patch admin_settings_path, params: { company: {
      company_id: other.id, name: "Agua editada", load_control_mode: "strict",
      driver_customer_creation_enabled: "1" } }
    assert_redirected_to admin_settings_path
    assert_equal "Agua editada", @company.reload.name
    assert_equal "off", @company.load_control_mode
    assert_not @company.driver_customer_creation_enabled?
    assert_equal "Otra", other.reload.name
  end

  test "cambio de dirección descarta el pin anterior aunque el PATCH lo reenvíe" do
    sign_in(@admin)
    patch admin_settings_path, params: { company: {
      depot_street: "Belgrano", depot_latitude: "-34.7", depot_longitude: "-58.4",
      depot_location_confirmed: "1" } }
    assert_redirected_to admin_settings_path
    @company.reload
    assert_nil @company.depot_coordinates
    assert_not @company.depot_location_confirmed?
  end

  test "desactivar correo conserva destinatarios y programación" do
    @company.update!(report_email_enabled: true, report_email_recipients: [ @admin.email_address ],
      report_email_frequency: "weekly", report_email_days: [ 3 ], report_email_hour: 17)
    sign_in(@admin)
    patch admin_settings_path, params: { company: {
      report_email_enabled: "0", report_email_recipients: [ "" ],
      report_email_frequency: "daily", report_email_days: [ 1 ], report_email_hour: 8 } }
    assert_redirected_to admin_settings_path
    @company.reload
    assert_not @company.report_email_enabled?
    assert_equal [ @admin.email_address ], @company.report_email_recipients
    assert_equal "weekly", @company.report_email_frequency
    assert_equal [ 3 ], @company.report_email_days
    assert_equal 17, @company.report_email_hour
  end

  test "configuración admin muestra sólo los cuatro bloques permitidos" do
    sign_in(@admin)
    get admin_settings_path
    assert_response :success
    assert_select "h2", text: "Datos de empresa"
    assert_select "h2", text: "Depósito / punto de salida"
    assert_select "h2", text: "Productos y precios"
    assert_select "h2", text: "Informe inteligente"
    assert_select "input[name='company[load_control_mode]']", count: 0
    assert_select "input[name='company[default_service_minutes]']", count: 0
    assert_select "[data-location-picker-target='panel'][hidden]"
    assert_select "input[name='company[depot_latitude]'][type='hidden']"
  end

  test "reparto general no muestra opciones de agua y mantiene sus precios legados" do
    general = Company.create!(name: "General", province_name: "Buenos Aires",
      water_enabled: true, water_price_20l: 1100, water_price_12l: 900)
    admin = general.users.create!(name: "Admin general", email_address: "config-general@test.com",
      password: "Password123!", role: "admin")
    sign_in(admin)
    get admin_settings_path
    assert_response :success
    assert_select "h2", text: "Informe inteligente", count: 0
    assert_select "input[name='company[water_enabled]']", count: 0
    assert_select "input[name='company[water_price_20l]']"
    patch admin_settings_path, params: { company: { water_price_20l: "1200", water_enabled: "0" } }
    assert_redirected_to admin_settings_path
    assert general.reload.water_enabled?
    assert_equal 1200, general.water_price_20l.to_i
  end

  test "super admin cambia operaciones y programa sin activar el correo" do
    sign_in(@super_admin)
    assert_enqueued_with(job: RefreshCommercialOpportunitiesJob, args: [ @company.id ]) do
      patch super_admin_company_path(@company), params: { company: {
        driver_orders_enabled: "1", commercial_suggestions_enabled: "1",
        commercial_min_purchases: "7", commercial_delay_multiplier: "2.3",
        report_email_frequency: "weekly", report_email_hour: "18", report_email_days: [ "", "2", "2" ] } }
    end
    assert_redirected_to super_admin_companies_path
    @company.reload
    assert @company.driver_orders_enabled?
    assert_equal 7, @company.commercial_min_purchases
    assert_equal 2.3, @company.commercial_delay_multiplier.to_f
    assert_equal [ 2 ], @company.report_email_days
    assert_not @company.report_email_enabled?
    assert_empty @company.report_email_recipients

    assert_no_enqueued_jobs do
      patch super_admin_company_path(@company), params: { company: { name: "Agua editada" } }
    end
  end

  test "super admin no cambia tipo ni atributos de otro perfil" do
    general = Company.create!(name: "General", province_name: "Buenos Aires",
      depot_street: "Mitre", depot_locality: @locality)
    sign_in(@super_admin)
    patch super_admin_company_path(general), params: { company: {
      driver_orders_enabled: "1", commercial_suggestions_enabled: "1", load_control_mode: "strict" } }
    assert_redirected_to super_admin_companies_path
    assert_not general.reload.driver_orders_enabled?
    assert_not general.commercial_suggestions_enabled?
    assert_equal "off", general.load_control_mode
    patch super_admin_company_path(@company), params: { company: { business_type: "general_delivery" } }
    assert_response :unprocessable_entity
    assert @company.reload.water_delivery?
  end

  test "control de carga no cambia con ruta publicada" do
    @company.delivery_routes.create!(scheduled_date: Date.current, status: "published")
    sign_in(@super_admin)
    patch super_admin_company_path(@company), params: { company: { load_control_mode: "strict" } }
    assert_response :unprocessable_entity
    assert_equal "off", @company.reload.load_control_mode
    assert_select "body", text: /no se puede cambiar con rutas operativas/
  end

  test "control de carga distingue cierre con rendición pendiente de ruta vacía" do
    empty_route = @company.delivery_routes.create!(scheduled_date: Date.current - 1.day, status: "completed")
    sign_in(@super_admin)
    patch super_admin_company_path(@company), params: { company: { load_control_mode: "informative" } }
    assert_redirected_to super_admin_companies_path
    assert_equal "informative", @company.reload.load_control_mode

    customer = @company.customers.create!(name: "Cliente", street: "Mitre", locality: @locality)
    @company.stops.create!(customer: customer, delivery_route: empty_route,
      scheduled_date: empty_route.scheduled_date, status: "no_purchase")
    patch super_admin_company_path(@company), params: { company: { load_control_mode: "strict" } }
    assert_response :unprocessable_entity
    assert_equal "informative", @company.reload.load_control_mode
  end

  test "alta de agua dinámica usa defaults propios sin contaminar reparto general" do
    sign_in(@super_admin)
    post super_admin_companies_path, params: { company: {
      name: "Nueva agua", province_name: "Buenos Aires", depot_street: "San Martín",
      depot_locality_id: @locality.id, business_type: "water_delivery" } }
    assert_redirected_to super_admin_companies_path
    water = Company.find_by!(name: "Nueva agua")
    assert water.driver_orders_enabled?
    assert water.driver_spontaneous_sales_enabled?
    assert water.driver_independent_collections_enabled?
    assert water.driver_customer_creation_enabled?
    assert water.commercial_suggestions_enabled?
    assert_not water.driver_customer_recurrence_enabled?
    assert_equal "off", water.load_control_mode
    assert_equal 5, water.default_service_minutes
    assert_not water.report_email_enabled?
    assert_empty water.report_email_recipients
    assert_empty water.customers

    post super_admin_companies_path, params: { company: {
      name: "Nueva general", province_name: "Buenos Aires", depot_street: "San Martín",
      depot_locality_id: @locality.id, business_type: "general_delivery" } }
    general = Company.find_by!(name: "Nueva general")
    assert_not general.driver_orders_enabled?
    assert_not general.commercial_suggestions_enabled?
    assert_equal 10, general.default_service_minutes
  end

  private

  def sign_in(user)
    post session_path, params: { email_address: user.email_address, password: "Password123!" }
  end
end
