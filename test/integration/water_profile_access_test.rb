require "test_helper"

class WaterProfileAccessTest < ActionDispatch::IntegrationTest
  setup do
    Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Acceso Agua")
    @company = Company.create!(name: "Acceso Agua", province_name: "Buenos Aires",
      business_type: "water_delivery", water_price_20l: 5000, water_price_12l: 3000)
    @admin = @company.users.create!(name: "Admin", email_address: "water-access-admin@test.com",
      password: "Password123!", role: "admin")
    post session_path, params: { email_address: @admin.email_address, password: "Password123!" }
  end

  test "publica visitas sin coordenadas y el repartidor descarga domicilio y cierra" do
    @company.update!(use_vehicles: true)
    driver = @company.users.create!(name: "Chofer", email_address: "sin-pin@test.com", password: "Password123!", role: "driver")
    customer = @company.customers.create!(name: "Sin pin", street: "Mitre", street_number: "123", locality: Locality.find_by!(name: "Acceso Agua"), water_usual_20l: 1)
    customer.customer_schedules.create!(company: @company, weekday: Date.current.cwday, starts_on: Date.current, interval_weeks: 1, usual_driver: driver, usual_order: 1)
    Planning::MaterializeDayStops.new(company: @company, scheduled_date: Date.current).call
    route = @company.delivery_routes.create!(driver: driver, scheduled_date: Date.current, status: "draft")
    stop = @company.stops.find_by!(customer: customer, scheduled_date: Date.current)
    stop.update!(delivery_route: route)
    assert_nil route.vehicle
    get admin_planning_path(date: Date.current)
    assert_select "section[aria-label='Ubicaciones pendientes']", count: 0
    assert_select "section", text: /Operaciones conciliadas/, count: 0
    assert_select "body", text: /a revisar pin/, count: 0
    assert_select "body", text: /ubicadas/, count: 0
    post publish_admin_delivery_route_path(route)
    assert_equal "published", route.reload.status

    delete session_path
    post session_path, params: { email_address: driver.email_address, password: "Password123!" }
    get driver_today_path(date: Date.current), as: :json
    snapshot = response.parsed_body.fetch("routes").first.fetch("stops").first
    assert_includes snapshot.fetch("address"), "Mitre 123"
    assert_nil snapshot["google_maps_url"]
    assert_nil snapshot["waze_url"]
    post driver_sync_operations_path, params: { operation_id: SecureRandom.uuid, action_type: "close_stop", payload: {
      stop_id: stop.id, payload_version: 2, water_visit_version: stop.reload.water_visit_version, status: "no_purchase", payments: { cash: "0", transfer: "0" }
    } }, as: :json
    assert_response :success
    assert_equal "no_purchase", stop.reload.status
    assert_equal "completed", route.reload.status

    delete session_path
    post session_path, params: { email_address: @admin.email_address, password: "Password123!" }
    post confirm_reconciliation_admin_delivery_route_path(route), params: { counted_cash: 0 }
    assert route.reload.route_reconciliation
    get admin_tracking_path(date: Date.current, view: "table")
    assert_response :success
    assert_select "#reconciliation-route-#{route.id}"
  end

  test "alta sin coordenadas y edición de pin no requieren confirmación" do
    locality = Locality.find_by!(name: "Acceso Agua")
    get new_admin_customer_path
    assert_response :success
    assert_select "input[name='confirm_location']", count: 0
    assert_select "input[name='manual_location_selected']", count: 1

    post admin_customers_path, params: {
      work_mode: "one_off",
      customer: { name: "Domicilio escrito", street: "Belgrano", street_number: "45", locality_id: locality.id }
    }
    assert_response :redirect
    customer = @company.customers.find_by!(name: "Domicilio escrito")
    assert_nil customer.coordinates
    assert_equal "unlocated", customer.location_status

    patch admin_customer_path(customer), params: {
      manual_location_selected: "1",
      customer: { latitude: "-34.70", longitude: "-58.40" }
    }
    assert_response :redirect
    customer.reload
    assert_equal [ -34.7, -58.4 ], customer.coordinates
    assert customer.location_manually_confirmed?
  end

  test "Repartos omite operaciones conciliadas y conserva su historial" do
    driver = @company.users.create!(name: "Chofer", email_address: "historial@test.com", password: "Password123!", role: "driver")
    customer = @company.customers.create!(name: "Cliente historial", street: "Mitre", locality: Locality.find_by!(name: "Acceso Agua"))
    route = @company.delivery_routes.create!(scheduled_date: Date.current, driver: driver, status: "published")
    stop = @company.stops.create!(scheduled_date: Date.current, customer: customer, delivery_route: route)
    operation = @company.sync_operations.create!(
      user: driver, operation_id: SecureRandom.uuid, action: "close_stop", stop: stop,
      delivery_route: route, status: "rejected", resolved_by: @admin, resolved_at: Time.current,
      resolution_decision: "duplicate", resolution_reason: "Cierre duplicado"
    )

    get admin_planning_path(date: Date.current)
    assert_response :success
    assert_select "section", text: /Operaciones conciliadas/, count: 0

    get admin_sync_operation_path(operation)
    assert_response :success
    assert_select "body", text: /Conciliado/
  end

  test "publicación masiva de agua respeta las demás validaciones" do
    @company.update!(use_vehicles: false)
    driver = @company.users.create!(name: "Chofer", email_address: "masiva-sin-pin@test.com", password: "Password123!", role: "driver")
    locality = Locality.find_by!(name: "Acceso Agua")
    customer = @company.customers.create!(name: "Pendiente", street: "Mitre", locality: locality,
      latitude: -34.7, longitude: -58.4, location_status: "needs_review")
    ready = @company.delivery_routes.create!(scheduled_date: Date.current, driver: driver, status: "draft")
    blocked = @company.delivery_routes.create!(scheduled_date: Date.current, status: "draft")
    [ ready, blocked ].each { |route| @company.stops.create!(scheduled_date: Date.current, customer: customer, delivery_route: route) }
    post admin_publish_all_planning_path(date: Date.current)
    assert_equal "published", ready.reload.status
    assert_equal "draft", blocked.reload.status
    assert_includes blocked.publication_errors, "Asigná un repartidor"
  end

  test "si se asigna vehículo a una ruta de agua, se conservan sus validaciones" do
    @company.update!(use_vehicles: true)
    driver = @company.users.create!(name: "Chofer", email_address: "vehiculo-agua@test.com", password: "Password123!", role: "driver")
    vehicle = @company.vehicles.create!(name: "En mantenimiento", vehicle_type: "van", status: "maintenance")
    customer = @company.customers.create!(name: "Cliente", street: "Mitre", locality: Locality.find_by!(name: "Acceso Agua"))
    route = @company.delivery_routes.create!(scheduled_date: Date.current, driver: driver, vehicle: vehicle, status: "draft")
    @company.stops.create!(scheduled_date: Date.current, customer: customer, delivery_route: route)

    assert_includes route.publication_errors, "Asigná un vehículo activo"
  end

  test "water profile cannot access generic deliveries or imports through guessed URLs" do
    get admin_deliveries_path
    assert_response :not_found
    get export_admin_deliveries_path(format: :csv)
    assert_response :not_found
    get admin_delivery_imports_path
    assert_response :not_found
    post admin_delivery_imports_path
    assert_response :not_found
  end

  test "admin registers advance and confirms transfer once" do
    locality = Locality.find_by!(name: "Acceso Agua")
    customer = @company.customers.create!(name: "Cliente", street: "Mitre", locality: locality)
    get admin_water_accounts_path
    assert_response :success
    get admin_water_account_path(customer)
    assert_response :success
    request_id = SecureRandom.uuid
    payment_params = { amount: "10000", method: "transfer", reference: "Banco", office_request_id: request_id }
    post admin_water_account_payments_path(customer), params: payment_params
    post admin_water_account_payments_path(customer), params: payment_params
    assert_response :redirect
    transfer = customer.water_payments.sole
    assert_equal "pending", transfer.status
    assert_equal 0, customer.water_account_balance
    patch admin_review_water_transfer_path(transfer), params: { decision: "confirmed" }
    patch admin_review_water_transfer_path(transfer), params: { decision: "confirmed" }
    assert_equal(-10_000, customer.water_account_balance)
    assert_equal 1, customer.water_account_entries.count
  end

  test "ajuste administrativo exige saldo confirmado y es idempotente" do
    locality = Locality.find_by!(name: "Acceso Agua")
    customer = @company.customers.create!(name: "Ajuste", street: "Mitre", locality: locality, water_account_opening_known: true)
    request_id = SecureRandom.uuid
    data = { direction: "credit", amount: "250.50", reason: "Corrección de cuenta", office_request_id: request_id }
    2.times { post admin_water_account_adjustments_path(customer), params: data }
    assert_response :redirect
    assert_equal BigDecimal("-250.50"), customer.water_account_balance
    assert_equal 1, customer.water_account_entries.where(kind: "adjustment").count
    post admin_water_account_adjustments_path(customer), params: data.merge(amount: "300")
    assert_equal BigDecimal("-250.50"), customer.water_account_balance

    unknown = @company.customers.create!(name: "Sin apertura", street: "Mitre", locality: locality)
    post admin_water_account_adjustments_path(unknown), params: data.merge(office_request_id: SecureRandom.uuid)
    assert_empty unknown.water_account_entries
    other = Company.create!(name: "Otra", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 1, water_price_12l: 1)
    outsider = other.customers.create!(name: "Ajeno", street: "Mitre", locality: locality)
    post admin_water_account_adjustments_path(outsider), params: data.merge(office_request_id: SecureRandom.uuid)
    assert_response :not_found
    driver = @company.users.create!(name: "Chofer", email_address: "water-adjust-driver@test.com", password: "Password123!", role: "driver")
    delete session_path
    post session_path, params: { email_address: driver.email_address, password: "Password123!" }
    post admin_water_account_adjustments_path(customer), params: data.merge(office_request_id: SecureRandom.uuid)
    assert_response :redirect
    assert_equal 1, customer.water_account_entries.where(kind: "adjustment").count
  end

  test "collections show company totals, filters, search and unknown opening" do
    locality = Locality.find_by!(name: "Acceso Agua")
    debtor = @company.customers.create!(name: "Almacén Sur", phone: "1122334455", street: "Mitre", locality: locality, water_account_opening_known: true)
    creditor = @company.customers.create!(name: "Kiosco Norte", street: "Mitre", locality: locality, water_account_opening_known: true)
    unknown = @company.customers.create!(name: "Saldo sin revisar", street: "Mitre", locality: locality)
    debtor.water_account_entries.create!(company: @company, kind: "opening", amount: 1000, actor: @admin)
    Water::RecordPayment.new(customer: creditor, actor: @admin, amount: 250, method: "cash", source: "office").call

    get admin_water_accounts_path
    assert_response :success
    assert_select "h1", "Cobranzas"
    assert_select "a", text: "Cobranzas"
    assert_select "div", text: /Total por cobrar/
    assert_select "div", text: /cliente con deuda/
    assert_select "div", text: /Clientes con saldo pendiente de confirmar/
    assert_select "tr", text: /Almacén Sur/
    assert_select "tr", text: /Kiosco Norte/, count: 0
    assert_select "tr", text: /Saldo sin revisar/, count: 0

    get admin_water_accounts_path(filter: "debt", q: "1122334455")
    assert_select "tr", text: /Almacén Sur/
    assert_select "tr", text: /Kiosco Norte/, count: 0
    get admin_water_accounts_path(filter: "all")
    assert_select "tbody tr", count: 3
    assert_select "div", text: /Total por cobrar/
    assert_includes response.body, "$1.000"
    assert_includes response.body, "$250"
    get admin_water_accounts_path(filter: "current")
    assert_select "tbody tr", count: 0
    get admin_water_accounts_path(filter: "credit")
    assert_select "tr", text: /Kiosco Norte/
    get admin_water_accounts_path(filter: "pending")
    assert_select "tr", text: /Saldo sin revisar/
    get admin_water_account_path(unknown)
    assert_select "td", text: "Saldo previo sin confirmar", count: 0
    assert_select "strong", text: "Saldo previo pendiente de confirmar"
  end

  test "collections combine route and search filters, paginate and register quick payments" do
    locality = Locality.find_by!(name: "Acceso Agua")
    driver = @company.users.create!(name: "Ruta Norte", email_address: "collections-driver@test.com", password: "Password123!", role: "driver")
    customers = 22.times.map do |i|
      customer = @company.customers.create!(name: "Cliente #{i.to_s.rjust(2, '0')}", street: "Mitre", phone: "1122334455", locality: locality, usual_driver: driver, water_account_opening_known: true)
      customer.water_account_entries.create!(company: @company, kind: "opening", amount: i + 1, actor: @admin)
      customer
    end
    get admin_water_accounts_path(filter: "debt", usual_driver_id: driver.id, q: "112233", sort: "debt")
    assert_response :success
    assert_select "tbody tr", count: 20
    assert_match(/Cliente 21.*Cliente 20/m, response.body)
    assert_select "a", text: "Siguiente"
    get admin_water_accounts_path(filter: "debt", usual_driver_id: driver.id, q: "112233", sort: "debt", page: 2)
    assert_select "tbody tr", count: 2
    customer = customers.last
    request_id = SecureRandom.uuid
    2.times do
      post admin_water_account_payments_path(customer), params: { amount: "22", method: "cash", office_request_id: request_id, return_to_listing: "1", filter: "debt", usual_driver_id: driver.id }
    end
    assert_redirected_to admin_water_accounts_path(filter: "debt", usual_driver_id: driver.id.to_s)
    assert_equal 1, customer.water_payments.count
    follow_redirect!
    assert_select "tbody tr", text: /Cliente 21/, count: 0
  end

  test "full address search stays within the company and payment fields have unique ids" do
    locality = Locality.find_by!(name: "Acceso Agua")
    customer = @company.customers.create!(name: "Cliente propio", street: "San Martín", street_number: "1350", locality: locality)
    @company.customers.create!(name: "Otro cliente", street: "Mitre", street_number: "10", locality: locality)
    other = Company.create!(name: "Otra empresa", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 5000, water_price_12l: 3000)
    other.customers.create!(name: "Cliente ajeno", street: "San Martín", street_number: "1350", locality: locality)

    [ "San Martín 1350", "San Martín 1350, Acceso Agua" ].each do |query|
      get admin_water_accounts_path(filter: "all", q: query)
      assert_select "tbody tr", count: 1
      assert_select "tbody tr", text: /Cliente propio/
      assert_not_includes response.body, "Cliente ajeno"
    end
    get admin_water_accounts_path(filter: "all")
    ids = css_select("dialog input[id], dialog select[id]").map { |node| node["id"] }
    assert_equal ids.uniq, ids
    assert_select "#payment-method-cash-#{customer.id}", count: 1
    assert_select "#payment-received-on-#{customer.id}", count: 1
  end

  test "listing context survives account actions and rejects invalid values" do
    locality = Locality.find_by!(name: "Acceso Agua")
    customer = @company.customers.create!(name: "Cliente contexto", street: "Mitre", locality: locality)
    context = { filter: "all", q: "Mitre", usual_driver_id: "none", sort: "name", page: "2" }
    get admin_water_account_path(customer, listing: context)
    assert_select "a[href=?]", admin_water_accounts_path(context), text: "Volver a cobranzas"
    assert_select 'input[name="listing[filter]"][value="all"]'
    post admin_water_account_payments_path(customer), params: { amount: "100", method: "cash", office_request_id: SecureRandom.uuid, listing: context }
    assert_redirected_to admin_water_account_path(customer, listing: context)
    follow_redirect!
    assert_select "a[href=?]", admin_water_accounts_path(context), text: "Volver a cobranzas"
    post admin_confirm_water_account_opening_path(customer), params: { direction: "none", office_request_id: SecureRandom.uuid, listing: context }
    assert_redirected_to admin_water_account_path(customer, listing: context)
    transfer = Water::RecordPayment.new(customer: customer, actor: @admin, amount: 50, method: "transfer", source: "office").call
    patch admin_review_water_transfer_path(transfer), params: { decision: "confirmed", listing: context }
    assert_redirected_to admin_water_account_path(customer, listing: context)
    get admin_water_account_path(customer, listing: { filter: "bad", sort: "bad", page: "-1", usual_driver_id: "invalid", return_url: "https://example.com" })
    assert_select "a[href=?]", admin_water_accounts_path, text: "Volver a cobranzas"
  end

  test "pending transfers have a separate notice and do not reduce confirmed debt" do
    locality = Locality.find_by!(name: "Acceso Agua")
    customer = @company.customers.create!(name: "Con transferencia", street: "Mitre", locality: locality, water_account_opening_known: true)
    customer.water_account_entries.create!(company: @company, kind: "opening", amount: 1000, actor: @admin)
    Water::RecordPayment.new(customer: customer, actor: @admin, amount: 300, method: "transfer", source: "office").call
    get admin_water_accounts_path
    assert_response :success
    assert_select "section", text: /transferencia pendiente.*300/m
    assert_select "tbody tr", text: /Con transferencia.*1.000/m
    assert_select "a", text: "Revisar transferencias"
    get admin_water_accounts_path(filter: "transfers")
    assert_select "tbody tr", text: /Con transferencia/
  end

  test "movement export filters office payments by effective date and exposes registration and review" do
    locality = Locality.find_by!(name: "Acceso Agua")
    customer = @company.customers.create!(name: "Pago fechado", street: "Mitre", locality: locality)
    yesterday = Date.current - 1.day
    payment = Water::RecordPayment.new(customer: customer, actor: @admin, amount: 250,
      method: "transfer", source: "office", received_on: yesterday.iso8601).call
    Water::ReviewTransfer.new(payment: payment, reviewer: @admin, decision: "confirmed").call
    driver = @company.users.create!(name: "Chofer", email_address: "dated-water-driver@test.com",
      password: "Password123!", role: "driver")
    route = @company.delivery_routes.create!(scheduled_date: yesterday, driver: driver, status: "published")
    stop = @company.stops.create!(customer: customer, delivery_route: route, scheduled_date: yesterday,
      status: "delivered", water_planned_20l: 1, water_delivered_20l: 1,
      water_unit_price_20l: 5000, completed_at: yesterday.in_time_zone.change(hour: 13))
    Water::RecordSale.new(stop: stop, actor: driver).call

    get admin_export_water_movements_path(format: :csv, from: yesterday, to: yesterday)
    assert_response :success
    assert_includes response.body, "Pago fechado"
    assert_includes response.body, "Fecha operación;Fecha sincronización o carga;Fecha confirmación;Fecha asiento"
    assert_includes response.body, payment.received_at.iso8601
    assert_includes response.body, payment.created_at.iso8601
    assert_includes response.body, payment.reviewed_at.iso8601
    assert_includes response.body, ";sale;#{stop.id};"

    get admin_export_water_movements_path(format: :csv, from: Date.current, to: Date.current)
    assert_response :success
    assert_not_includes response.body, "Pago fechado"
  end

  test "generic profile cannot open water accounts" do
    generic = Company.create!(name: "General", province_name: "Buenos Aires")
    admin = generic.users.create!(name: "General", email_address: "general-access-admin@test.com",
      password: "Password123!", role: "admin")
    delete session_path
    post session_path, params: { email_address: admin.email_address, password: "Password123!" }
    get admin_water_accounts_path
    assert_response :not_found
  end

  test "water customer import blocks new CSV uploads" do
    Tempfile.create([ "water-customers", ".csv" ]) do |file|
      file.write("Codigo Cliente;Nombre;Direccion;Localidad;Consumo 20 L;Saldo inicial 20l;Deuda inicial\n0007;Casa Pérez;Mitre 123;Acceso Agua;2;1;1.234,50\n")
      file.flush
      upload = Rack::Test::UploadedFile.new(file.path, "text/csv")
      post admin_customer_imports_path, params: { customer_import: { source_file: upload } }
    end
    assert_redirected_to admin_customer_imports_path
    assert_empty @company.customer_imports
    assert_equal 0, @company.customers.count
  end

  test "manual customer opening is atomic and exports stay tenant scoped" do
    locality = Locality.find_by!(name: "Acceso Agua")
    post admin_customers_path, params: { customer: {
      name: "Casa", street: "Mitre", locality_id: locality.id, water_usual_20l: 2
    }, work_mode: "one_off", water_incorporation: "existing", water_opening_known: "1", water_opening_debt: "1.234,50",
       water_initial_20l: "2" }
    assert_response :redirect
    customer = @company.customers.find_by!(name: "Casa")
    assert_equal BigDecimal("1234.50"), customer.water_account_balance
    assert_equal 0, customer.reload.water_balance_20l
    assert customer.water_account_opening_known?

    get admin_export_water_accounts_path(format: :csv)
    assert_response :success
    assert_includes response.body, "Casa"
    get admin_export_water_movements_path(format: :csv)
    assert_response :success
    assert_includes response.body, "1234.50"

    post admin_customers_path, params: { customer: {
      name: "Otra", street: "Mitre", locality_id: locality.id
    }, work_mode: "one_off", water_incorporation: "existing", water_opening_known: "1", water_opening_debt: "1.234" }
    assert_response :unprocessable_entity
    assert_not @company.customers.exists?(name: "Otra")
  end

  test "water account endpoints and exports exclude another company" do
    locality = Locality.find_by!(name: "Acceso Agua")
    other = Company.create!(name: "Otra Agua", province_name: "Buenos Aires",
      business_type: "water_delivery", water_price_20l: 7000, water_price_12l: 4000)
    foreign = other.customers.create!(name: "CLIENTE AJENO", street: "Mitre", locality: locality)
    foreign.water_account_entries.create!(company: other, kind: "opening", amount: 9999)

    get admin_water_accounts_path(filter: "all")
    assert_response :success
    assert_not_includes response.body, "CLIENTE AJENO"
    get admin_water_account_path(foreign)
    assert_response :not_found
    post admin_water_account_payments_path(foreign), params: {
      amount: "100", method: "cash", office_request_id: SecureRandom.uuid
    }
    assert_response :not_found
    get admin_export_water_accounts_path(format: :csv)
    assert_response :success
    assert_not_includes response.body, "CLIENTE AJENO"
    get admin_export_water_movements_path(format: :csv)
    assert_response :success
    assert_not_includes response.body, "CLIENTE AJENO"
  end

  test "water admin cannot disable profile through forged settings" do
    patch admin_settings_path, params: { company: { water_enabled: "0" } }
    assert_response :unprocessable_entity
    assert @company.reload.water_enabled?
  end

  test "driver snapshot exposes water account without generic delivery fields" do
    locality = Locality.find_by!(name: "Acceso Agua")
    customer = @company.customers.create!(name: "Cliente", street: "Mitre", locality: locality,
      water_usual_20l: 2)
    driver = @company.users.create!(name: "Repartidor", email_address: "water-access-driver@test.com",
      password: "Password123!", role: "driver")
    route = @company.delivery_routes.create!(scheduled_date: Date.current, driver: driver, status: "published")
    @company.stops.create!(scheduled_date: Date.current, customer: customer, delivery_route: route,
      water_planned_20l: 2, water_unit_price_20l: 5000)
    replacement = @company.users.create!(name: "Repartidor suplente", email_address: "replacement-water-driver@test.com",
      password: "Password123!", role: "driver")
    route.update!(driver: replacement)
    delete session_path
    post session_path, params: { email_address: replacement.email_address, password: "Password123!" }

    get driver_today_path(date: Date.current), as: :json
    assert_response :success
    data = response.parsed_body
    assert_equal "water_delivery", data["business_type"]
    assert_equal %w[cash transfer], data["allowed_payment_methods"]
    stop_data = data["routes"].first["stops"].first
    assert_equal "10000.0", stop_data["estimated_sale"]
    assert_equal "0.0", stop_data["account_balance"]
    assert_equal false, stop_data["account_opening_known"]
    assert_not stop_data.key?("remito_number")
    assert_not stop_data.key?("packages_count")
    assert_not stop_data.key?("payment_method")
  end

  test "water visit form and endpoint omit and reject generic fields" do
    locality = Locality.find_by!(name: "Acceso Agua")
    customer = @company.customers.create!(name: "Cliente", street: "Mitre", locality: locality)
    get new_admin_stop_path(date: Date.current)
    assert_response :success
    assert_no_match(/N° Remito|Resumen de mercadería|Bultos|Peso \(kg\)/, response.body)

    post admin_stops_path, params: { stop: {
      scheduled_date: Date.current, customer_id: customer.id, water_planned_20l: 2,
      water_demand_confirmed: "0"
    } }
    assert_response :redirect
    assert_equal 1, @company.stops.count
    assert_equal 10_000, @company.stops.sole.amount_to_collect

    post admin_stops_path, params: { stop: {
      scheduled_date: Date.current, customer_id: customer.id, remito_number: "FALSO"
    } }
    assert_response :unprocessable_entity
    assert_equal 1, @company.stops.count
  end

  test "manual water incident is an operational alert without closing or charging" do
    locality = Locality.find_by!(name: "Acceso Agua")
    customer = @company.customers.create!(name: "Cliente", street: "Mitre", locality: locality)
    driver = @company.users.create!(name: "Repartidor", email_address: "water-incident-driver@test.com",
      password: "Password123!", role: "driver")
    route = @company.delivery_routes.create!(scheduled_date: Date.current, driver: driver, status: "published")
    stop = @company.stops.create!(scheduled_date: Date.current, customer: customer, delivery_route: route)
    cause = @company.incident_causes.find_by!(code: "absent")

    get new_admin_incident_path(date: Date.current)
    assert_response :success
    assert_no_match(/Bultos pendientes|Medio de pago|Remitos con mercadería/, response.body)
    post admin_incidents_path, params: { incident: {
      delivery_route_id: route.id, stop_id: stop.id, incident_cause_id: cause.id, notes: "No atiende"
    } }
    assert_response :redirect
    assert_equal "pending", stop.reload.status
    assert_equal 0, customer.water_account_entries.count
    assert_equal 0, customer.water_payments.count
    assert_equal "pending_visit", @company.incidents.find_by!(stop: stop).outcome

    post admin_incidents_path, params: { incident: {
      delivery_route_id: route.id, stop_id: stop.id, incident_cause_id: cause.id,
      collected_amount: "100", payment_method: "check"
    } }
    assert_response :unprocessable_entity
  end

  test "anticipos, cobros y rendición conservan la deuda y el snapshot ante una confirmación posterior" do
    locality = Locality.find_by!(name: "Acceso Agua")
    driver = @company.users.create!(name: "Chofer caja", email_address: "water-cash-scenarios@test.com", password: "Password123!", role: "driver")
    route = @company.delivery_routes.create!(scheduled_date: Date.current, driver: driver, status: "published")
    cash_customer = @company.customers.create!(name: "Cliente efectivo", street: "Mitre", locality: locality, water_account_opening_known: true)
    transfer_customer = @company.customers.create!(name: "Cliente transferencia", street: "Belgrano", locality: locality, water_account_opening_known: true)
    cash_stop = @company.stops.create!(scheduled_date: Date.current, customer: cash_customer, delivery_route: route, water_planned_20l: 2, water_unit_price_20l: 8000)
    transfer_stop = @company.stops.create!(scheduled_date: Date.current, customer: transfer_customer, delivery_route: route, water_planned_20l: 1, water_unit_price_20l: 5000)
    Water::RecordPayment.new(customer: cash_customer, stop: cash_stop, actor: @admin, amount: 1000, method: "cash", source: "office").call
    Water::RecordPayment.new(customer: transfer_customer, stop: transfer_stop, actor: @admin, amount: 2000, method: "cash", source: "office").call
    [ [ cash_stop, 2, "10000", "0" ], [ transfer_stop, 1, "0", "3000" ] ].each do |stop, delivered, cash, transfer|
      result = DriverSync::ProcessOperation.new(user: driver, params: { operation_id: SecureRandom.uuid, action: "close_stop", payload: {
        stop_id: stop.id, payload_version: 2, water_visit_version: stop.water_visit_version, status: "delivered",
        water_delivered_20l: delivered, payments: { cash: cash, transfer: transfer }
      } }).call
      assert_equal "applied", result.operation.status, result.operation.error_message
    end
    assert_equal 5000, cash_customer.water_account_balance
    assert_equal 3000, transfer_customer.water_account_balance
    assert_equal 3000, transfer_customer.water_pending_transfers

    get admin_tracking_path(date: Date.current, view: "table")
    assert_response :success
    assert_select "#tracking-stop-#{cash_stop.id}", text: /10\.000.*Efectivo/m
    assert_select "#tracking-stop-#{transfer_stop.id}", text: /3\.000.*Transferencia a confirmar/m
    assert_select "#tracking-day-totals", text: /Transferencias a revisar.*3\.000.*Transferencias confirmadas.*0/m
    assert_select "#tracking-reconciliations", text: /Pendiente de rendición/

    post confirm_reconciliation_admin_delivery_route_path(route), params: { counted_cash: "9900", reason: "Faltante contado" }
    reconciliation = route.reload.route_reconciliation
    assert_equal 10000, reconciliation.expected_cash
    assert_equal 10000, reconciliation.collected_total
    assert_equal(-100, reconciliation.difference)
    snapshot = reconciliation.collections_snapshot.deep_dup
    get admin_tracking_path(date: Date.current, view: "table")
    assert_select "#reconciliation-route-#{route.id}", text: /Rendida con diferencia de efectivo/
    assert_select "#reconciliation-route-#{route.id}", text: /movimientos posteriores/, count: 0

    transfer = transfer_stop.water_payments.find_by!(method: "transfer")
    patch admin_review_water_transfer_path(transfer), params: { decision: "confirmed" }
    assert_equal 0, transfer_customer.water_account_balance
    assert_equal 0, transfer_customer.water_pending_transfers
    assert_equal snapshot, reconciliation.reload.collections_snapshot
    assert_equal(-100, reconciliation.difference)
    assert_equal 10000, reconciliation.collected_total
    assert reconciliation.needs_review?
    get admin_tracking_path(date: Date.current, view: "table")
    assert_select "#reconciliation-route-#{route.id}", text: /Rendida con diferencia de efectivo.*Requiere revisión por movimientos posteriores/m
    assert_select "#tracking-stop-#{transfer_stop.id}", text: /3\.000.*Transferencia confirmada/m
    assert_select "#tracking-day-totals", text: /Transferencias confirmadas.*3\.000/m

    delete session_path
    post session_path, params: { email_address: driver.email_address, password: "Password123!" }
    get driver_today_path(date: Date.current), as: :json
    stops = response.parsed_body.fetch("routes").first.fetch("stops").index_by { |stop| stop.fetch("id") }
    assert_equal "16000.0", stops.fetch(cash_stop.id).fetch("actual_sale")
    assert_equal "5000.0", stops.fetch(cash_stop.id).fetch("account_balance")
    assert_equal "5000.0", stops.fetch(transfer_stop.id).fetch("actual_sale")
    assert_equal "0.0", stops.fetch(transfer_stop.id).fetch("account_balance")
  end

  test "las tarjetas de planificación muestran cantidades reales y tamaños" do
    locality = Locality.find_by!(name: "Acceso Agua")
    driver = @company.users.create!(name: "Chofer tarjetas", email_address: "water-card@test.com", password: "Password123!", role: "driver")
    customer = @company.customers.create!(name: "Cliente tarjetas", street: "Mitre", locality: locality)
    route = @company.delivery_routes.create!(scheduled_date: Date.current, driver: driver, status: "in_progress")
    @company.stops.create!(scheduled_date: Date.current, customer: customer, delivery_route: route, status: "partially_delivered",
      water_planned_20l: 2, water_delivered_20l: 1, water_returned_20l: 2, water_pending_20l_count: 1, water_unit_price_20l: 8000)
    get admin_planning_path(date: Date.current, route_id: route.id)
    assert_response :success
    assert_match(/Entregados:.*1 Bidón de agua de 20 L/m, response.body)
    assert_match(/Vacíos retirados:.*2 × Bidón de 20 L/m, response.body)
    assert_match(/Pendientes:.*1 Bidón de agua de 20 L/m, response.body)
    assert_match(/Venta:.*8\.000/m, response.body)
    assert_no_match(/Vacíos 2 \/ 0/, response.body)
  end

  test "water reconciliation counts route cash and flags later transfer confirmation" do
    locality = Locality.find_by!(name: "Acceso Agua")
    customer = @company.customers.create!(name: "Cliente", street: "Mitre", locality: locality)
    driver = @company.users.create!(name: "Repartidor", email_address: "water-recon-driver@test.com",
      password: "Password123!", role: "driver")
    route = @company.delivery_routes.create!(scheduled_date: Date.current, driver: driver, status: "published")
    stop = @company.stops.create!(scheduled_date: Date.current, customer: customer, delivery_route: route,
      water_planned_20l: 2, water_unit_price_20l: 5000)
    Water::RecordPayment.new(customer: customer, stop: stop, actor: @admin,
      amount: 2000, method: "cash", source: "office").call
    result = DriverSync::ProcessOperation.new(user: driver, params: {
      operation_id: SecureRandom.uuid, action: "close_stop", payload: {
        stop_id: stop.id, payload_version: 2, water_visit_version: stop.water_visit_version, status: "delivered", water_delivered_20l: 2,
        payments: { cash: "3000", transfer: "5000" }
      }
    }).call
    assert_equal "applied", result.operation.status, result.operation.error_message
    get admin_tracking_path(date: Date.current, view: "table")
    assert_response :success
    assert_match(/Venta confirmada/, response.body)
    assert_no_match(/Saldo entregado/, response.body)
    assert_select "#tracking-stop-#{stop.id}", text: /3\.000.*Efectivo.*5\.000.*Transferencia a confirmar/m
    get admin_reports_path(route_id: route.id)
    assert_response :success
    assert_match(/Venta real/, response.body)
    assert_no_match(/Remito:/, response.body)
    get reconciliation_admin_delivery_route_path(route)
    assert_response :success
    assert_match(/Efectivo esperado:.*3\.000/m, response.body)
    post confirm_reconciliation_admin_delivery_route_path(route), params: { counted_cash: 3000, return_to_tracking: "1", date: Date.current.iso8601, driver_id: driver.id, search: "Cliente", visit_status: "delivered" }
    assert_redirected_to admin_tracking_path(date: Date.current.iso8601, driver_id: driver.id, search: "Cliente", visit_status: "delivered")
    assert_equal 3000, route.reload.route_reconciliation.expected_cash
    assert_equal 3000, route.route_reconciliation.collected_total
    transfer = stop.water_payments.find_by!(method: "transfer")
    Water::ReviewTransfer.new(payment: transfer, reviewer: @admin, decision: "confirmed").call
    assert route.route_reconciliation.reload.needs_review?
    get admin_tracking_path(date: Date.current, view: "table")
    assert_select "#reconciliation-route-#{route.id}", text: /Rendida sin diferencia.*Requiere revisión por movimientos posteriores/m
  end
end
