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

  test "admin y soporte impersonado no tienen ruta de configuración" do
    sign_in(@admin)
    get "/admin/configuracion"
    assert_response :not_found
    patch "/admin/configuracion", params: { company: { name: "No permitido", load_control_mode: "strict" } }
    assert_response :not_found
    assert_equal "Agua", @company.reload.name
    get admin_planning_path
    assert_select "a[href='/admin/configuracion']", count: 0

    delete session_path
    sign_in(@super_admin)
    post impersonate_super_admin_company_path(@company), params: { reason: "Revisión de configuración" }
    patch "/admin/configuracion", params: { company: { name: "Tampoco permitido" } }
    assert_response :not_found
    assert_equal "Agua", @company.reload.name
  end

  test "super admin conserva el pin anterior sólo si no cambia la dirección" do
    sign_in(@super_admin)
    patch super_admin_company_path(@company), params: { company: {
      depot_street: "Belgrano", depot_latitude: "-34.7", depot_longitude: "-58.4",
      depot_location_confirmed: "1" } }
    assert_redirected_to super_admin_companies_path
    @company.reload
    assert_not @company.depot_location_confirmed?

    patch super_admin_company_path(@company), params: { company: {
      depot_street: "San Martín", depot_latitude: "-34.71", depot_longitude: "-58.41",
      depot_location_confirmed: "1" } }
    assert_redirected_to super_admin_companies_path
    assert_equal [ -34.71, -58.41 ], @company.reload.depot_coordinates
    assert @company.depot_location_confirmed?
  end

  test "super admin activa el correo sólo con administradores activos" do
    sign_in(@super_admin)
    patch super_admin_company_path(@company), params: { company: {
      report_email_enabled: "1", report_email_recipients: [ "ajeno@test.com" ] } }
    assert_response :unprocessable_entity
    assert_not @company.reload.report_email_enabled?

    patch super_admin_company_path(@company), params: { company: {
      report_email_enabled: "1", report_email_recipients: [ @admin.email_address ] } }
    assert_redirected_to super_admin_companies_path
    assert_equal [ @admin.email_address ], @company.reload.report_email_recipients

    patch super_admin_company_path(@company), params: { company: {
      report_email_enabled: "0", report_email_recipients: [ "" ] } }
    assert_redirected_to super_admin_companies_path
    assert_not @company.reload.report_email_enabled?
    assert_equal [ @admin.email_address ], @company.report_email_recipients
  end

  test "edición super admin muestra depósito, informe y precios históricos cuando aplican" do
    sign_in(@super_admin)
    get edit_super_admin_company_path(@company)
    assert_response :success
    assert_select "[data-location-picker-target='panel'][hidden]"
    assert_select "input[name='company[depot_latitude]'][type='hidden']"
    assert_select "input[name='company[report_email_enabled]']"
    assert_select "input[name='company[water_price_20l]']"
  end

  test "búsqueda del depósito pertenece a Super Admin" do
    sign_in(@admin)
    post geocode_depot_super_admin_company_path(@company), params: { locality_id: @locality.id }
    assert_response :redirect
    delete session_path
    sign_in(@super_admin)
    post geocode_depot_super_admin_company_path(@company), params: { locality_id: @locality.id }
    assert_response :unprocessable_entity
    assert_equal "Completá calle y localidad del depósito.", response.parsed_body["error"]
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
    assert_select "body", text: /No se puede cambiar el modo de reparto con rutas operativas/
  end

  test "control de carga distingue ruta sin control físico de rendición pendiente" do
    empty_route = @company.delivery_routes.create!(scheduled_date: Date.current - 1.day, status: "completed")
    sign_in(@super_admin)
    patch super_admin_company_path(@company), params: { company: { load_control_mode: "informative" } }
    assert_redirected_to super_admin_companies_path
    assert_equal "informative", @company.reload.load_control_mode

    customer = @company.customers.create!(name: "Cliente", street: "Mitre", locality: @locality)
    @company.stops.create!(customer: customer, delivery_route: empty_route,
      scheduled_date: empty_route.scheduled_date, status: "no_purchase")
    patch super_admin_company_path(@company), params: { company: { load_control_mode: "strict" } }
    assert_redirected_to super_admin_companies_path
    assert_equal "strict", @company.reload.load_control_mode

    driver = @company.users.create!(name: "Repartidor", email_address: "config-driver@test.com", password: "Password123!", role: "driver")
    empty_route.update!(driver: driver)
    @company.water_payments.create!(customer: customer, delivery_route: empty_route, actor: driver,
      amount: 100, method: "cash", status: "confirmed", source: "driver", received_at: Time.current)
    patch super_admin_company_path(@company), params: { company: { load_control_mode: "off" } }
    assert_response :unprocessable_entity
    assert_equal "strict", @company.reload.load_control_mode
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
