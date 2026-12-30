require "test_helper"

class ReconciliationFlowTest < ActionDispatch::IntegrationTest
  setup do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Rendición simple")
    @company = Company.create!(name: "Rendición simple", province_name: "Buenos Aires", business_type: "water_delivery",
      water_price_20l: 1000, water_price_12l: 600)
    @admin = @company.users.create!(name: "Admin", email_address: "recon-simple-admin@test.com", password: "Password123!", role: "admin")
    @driver = @company.users.create!(name: "Repartidor", email_address: "recon-simple-driver@test.com", password: "Password123!", role: "driver")
    @customer = @company.customers.create!(name: "Cliente", street: "Mitre", locality: locality)
    @date = Date.current - 1.day
    @route = @company.delivery_routes.create!(scheduled_date: @date, driver: @driver, status: "completed")
    @company.stops.create!(scheduled_date: @date, customer: @customer, delivery_route: @route, status: "no_purchase")
    post session_path, params: { email_address: @admin.email_address, password: "Password123!" }
  end

  test "una ruta finalizada sin caja ni carga no exige ni registra rendición" do
    assert_equal :not_required, @route.reconciliation_status
    assert_equal 0, IntelligentReports::Source.new(company: @company, from: @date, to: @date).unreconciled_routes.count
    get admin_planning_path(date: @date, selection: "route:#{@route.id}")
    assert_response :success
    assert_select ".rh-control-pane-footer", 0
    assert_select ".rh-reconciliations-dialog", 0
    assert_select ".rh-control-context", text: /No requiere rendición/
    assert_select "a", text: "Rendir", count: 0
    post confirm_reconciliation_admin_delivery_route_path(@route), params: { counted_cash: "0" }
    assert_nil @route.reload.route_reconciliation
  end

  test "las transferencias siguen separadas y el efectivo real activa la rendición" do
    payment("transfer", "pending", 800)
    assert_equal :not_required, @route.reconciliation_status
    payment("cash", "confirmed", 1200)
    assert_equal :pending, @route.reconciliation_status
    assert_equal 1, IntelligentReports::Source.new(company: @company, from: @date, to: @date).unreconciled_routes.count
    get admin_planning_path(date: @date, selection: "route:#{@route.id}")
    assert_select ".rh-control-context a", text: "Rendir"
    assert_select ".rh-control-attention", text: /1 rendición pendiente/
    get reconciliation_admin_delivery_route_path(@route)
    assert_select "input[name='counted_cash'][value]", 0
    assert_select "input[name='counted_cash']", 1
    assert_select "body", text: /Transferencias a revisar por separado/

    post confirm_reconciliation_admin_delivery_route_path(@route), params: { counted_cash: "1200" }
    reconciliation = @route.reload.route_reconciliation
    assert_equal 1200, reconciliation.expected_cash
    assert_equal 1200, reconciliation.counted_cash
    assert_equal 0, reconciliation.difference
    assert_equal 0, IntelligentReports::Source.new(company: @company, from: @date, to: @date).unreconciled_routes.count
  end

  test "faltante y sobrante conservan motivo y auditoría" do
    payment("cash", "confirmed", 1200)
    post confirm_reconciliation_admin_delivery_route_path(@route), params: { counted_cash: "1100" }
    assert_nil @route.reload.route_reconciliation
    post confirm_reconciliation_admin_delivery_route_path(@route), params: { counted_cash: "1100", reason: "Faltan billetes en caja" }
    assert_equal(-100, @route.reload.route_reconciliation.difference)
    assert_equal "Faltan billetes en caja", @route.route_reconciliation.reason
    assert_equal @admin, @route.route_reconciliation.confirmed_by

    other = @company.delivery_routes.create!(scheduled_date: @date, driver: @driver, status: "completed")
    @company.stops.create!(scheduled_date: @date, customer: @customer, delivery_route: other, status: "no_purchase")
    payment("cash", "confirmed", 200, route: other)
    post confirm_reconciliation_admin_delivery_route_path(other), params: { counted_cash: "250", reason: "Sobrante contado" }
    assert_equal 50, other.reload.route_reconciliation.difference
  end

  test "carga física requiere conteo sin pedir efectivo inexistente" do
    @company.update!(load_control_mode: "informative")
    product = @company.products.first
    @route.route_load_movements.create!(company: @company, actor: @admin, product: product,
      kind: "initial", quantity: 2, origin: "Depósito", occurred_at: Time.current)
    assert_equal :pending, @route.reconciliation_status
    get reconciliation_admin_delivery_route_path(@route)
    assert_select "input[name='counted_cash'][type='hidden'][value='0']"
    assert_select "input[name='product_counts[#{product.id}]']"
    post confirm_reconciliation_admin_delivery_route_path(@route), params: {
      counted_cash: "0", product_counts: { product.id.to_s => "2" } }
    assert @route.reload.route_reconciliation
    assert_equal 2, @route.route_reconciliation.load_snapshot.fetch("counted_products").fetch(product.id.to_s)
  end

  test "una empresa de reparto general sólo rinde efectivo de visitas cerradas" do
    company = Company.create!(name: "Reparto general", province_name: "Buenos Aires")
    driver = company.users.create!(name: "Repartidor general", email_address: "recon-general-driver@test.com",
      password: "Password123!", role: "driver")
    customer = company.customers.create!(name: "Cliente general", street: "Sarmiento", locality: @customer.locality)
    route = company.delivery_routes.create!(scheduled_date: @date, driver: driver, status: "completed")
    stop = company.stops.create!(scheduled_date: @date, customer: customer, delivery_route: route,
      status: "delivered", payment_method: "transfer", collected_amount: 300)
    assert_equal :not_required, route.reconciliation_status
    stop.update!(payment_method: "cash")
    assert_equal :pending, route.reconciliation_status
    assert_equal 300, route.expected_cash
    assert_equal 1, IntelligentReports::Source.new(company: company, from: @date, to: @date).unreconciled_routes.count
  end

  test "una ruta todavía en reparto no se puede rendir aunque tenga efectivo" do
    payment("cash", "confirmed", 400)
    @route.update!(status: "in_progress")
    assert_equal :not_ready, @route.reconciliation_status
    post confirm_reconciliation_admin_delivery_route_path(@route), params: { counted_cash: "400" }
    assert_nil @route.reload.route_reconciliation
    assert_match(/Finalizá la ruta/, flash[:alert])
  end

  private

  def payment(method, status, amount, route: @route)
    @company.water_payments.create!(customer: @customer, actor: @driver, delivery_route: route,
      method: method, status: status, source: "driver", amount: amount, received_at: @date.noon)
  end
end
