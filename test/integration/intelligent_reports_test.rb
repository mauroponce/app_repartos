require "test_helper"

class IntelligentReportsTest < ActionDispatch::IntegrationTest
  setup do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Informe")
    @company = Company.create!(name: "Agua informe", province_name: "Buenos Aires", business_type: "water_delivery",
      water_price_20l: 1000, water_price_12l: 600)
    @admin = @company.users.create!(name: "Dueña", email_address: "informe-admin@test.com", password: "password123", role: "admin")
    @driver = @company.users.create!(name: "Repartidor", email_address: "informe-driver@test.com", password: "password123", role: "driver")
    @customer = @company.customers.create!(name: "Cliente", street: "Mitre", locality: locality,
      water_account_opening_known: true)
    @date = Time.current.in_time_zone(@company.time_zone).to_date - 1.day
  end

  test "jornada sin actividad y empresa nueva no inventan ventas ni comparación" do
    data = build_report
    assert_equal 0, data.dig(:metrics, :sales)
    assert_equal 0, data.dig(:metrics, :cash)
    assert_nil data[:comparison]
    assert_empty data[:recommendations]
    assert_not data[:preliminary]
  end

  test "separa ventas, cobros y transferencias y actualiza el informe preliminar" do
    route = @company.delivery_routes.create!(driver: @driver, scheduled_date: @date, status: "published")
    stop = @company.stops.create!(customer: @customer, delivery_route: route, scheduled_date: @date,
      status: "delivered", completed_at: @date.noon, water_planned_20l: 2, water_delivered_20l: 2,
      water_unit_price_20l: 1000, water_unit_price_12l: 600)
    Water::RecordSale.new(stop: stop, actor: @driver).call
    cash = @company.water_payments.create!(customer: @customer, stop: stop, delivery_route: route, actor: @driver,
      amount: 500, method: "cash", status: "confirmed", source: "driver", received_at: @date.noon)
    @company.water_account_entries.create!(customer: @customer, stop: stop, payment: cash, actor: @driver,
      kind: "payment", amount: -500)
    @company.water_payments.create!(customer: @customer, stop: stop, delivery_route: route, actor: @driver,
      amount: 300, method: "transfer", status: "pending", source: "driver", received_at: @date.noon)
    report = @company.intelligent_reports.create!(period_kind: "daily", period_start: @date, period_end: @date)
    first = report.refresh!.snapshot.deep_symbolize_keys
    assert first[:preliminary]
    assert_equal 2000, first.dig(:metrics, :sales).to_d
    assert_equal 500, first.dig(:metrics, :cash).to_d
    assert_equal 300, first.dig(:metrics, :transfers_pending).to_d
    assert_equal 1500, first.dig(:metrics, :credit_sales).to_d
    assert_equal 2, first.dig(:metrics, :products).values.sum

    route.update!(status: "completed")
    RefreshIntelligentReportsJob.perform_now(@company.id, @date)
    second = report.reload.snapshot.deep_symbolize_keys
    assert_not second[:preliminary]
    assert_equal first.dig(:metrics, :sales), second.dig(:metrics, :sales)
    assert report.generated_at
  end

  test "un ajuste que anula la venta no mantiene facturación ficticia" do
    route = @company.delivery_routes.create!(driver: @driver, scheduled_date: @date, status: "completed")
    stop = @company.stops.create!(customer: @customer, delivery_route: route, scheduled_date: @date,
      status: "delivered", water_planned_20l: 1, water_delivered_20l: 1,
      water_unit_price_20l: 1000, water_unit_price_12l: 600)
    Water::RecordSale.new(stop: stop, actor: @driver).call
    @company.water_account_entries.create!(customer: @customer, stop: stop, actor: @admin, kind: "adjustment",
      amount: -1000, reason: "Venta anulada")
    data = build_report
    assert_equal 0, data.dig(:metrics, :sales)
    assert_equal 0, data.dig(:metrics, :buyers)
  end

  test "dos sugerencias sobre una venta cuentan una sola facturación y ningún pedido pendiente como venta" do
    route = @company.delivery_routes.create!(driver: @driver, scheduled_date: @date, status: "completed")
    stop = @company.stops.create!(customer: @customer, delivery_route: route, scheduled_date: @date,
      status: "delivered", water_planned_20l: 1, water_delivered_20l: 1,
      water_unit_price_20l: 1000, water_unit_price_12l: 600)
    Water::RecordSale.new(stop: stop, actor: @driver).call
    2.times do |index|
      @company.commercial_opportunities.create!(customer: @customer, key: "duplicada-#{index}",
        kind: "lapsed", status: "converted", source_signature: "señal-#{index}",
        explanation: "Compra pendiente", suggested_action: "Consultar", generated_at: @date.noon,
        handled_at: Time.current, result_stop: stop, result_action: "close_stop")
    end
    data = build_report
    assert_equal 1, data.dig(:metrics, :recommendation_sales)
    assert_equal 1, data.dig(:metrics, :recovered_customers)
    assert_equal 1000, data.dig(:metrics, :opportunity_revenue)
  end

  test "pedido offline se cuenta al registrarse y no se confunde con venta" do
    @company.update!(driver_orders_enabled: true, commercial_suggestions_enabled: true)
    @company.intelligent_reports.create!(period_kind: "daily", period_start: @date, period_end: @date)
    opportunity = @company.commercial_opportunities.create!(customer: @customer, key: "pedido-atrasado",
      kind: "lapsed", source_signature: "firma-1", explanation: "Consultar compra",
      suggested_action: "Preguntar", generated_at: @date.noon)
    water = @company.products.find_by!(historical_key: "water_20l")
    result = nil
    assert_enqueued_with(job: RefreshIntelligentReportsJob, args: [ @company.id, @date ]) do
      result = DriverSync::ProcessOperation.new(user: @driver, params: {
        operation_id: SecureRandom.uuid, action: "create_order",
        client_recorded_at: @date.in_time_zone(@company.time_zone).change(hour: 16).iso8601,
        payload: { customer_id: @customer.id, scheduled_date: (Date.current + 2.days).iso8601,
          products: [ { product_id: water.id, quantity: 1, unit_price: "1000" } ],
          commercial_opportunity_id: opportunity.id, commercial_source_signature: opportunity.source_signature }
      }).call.operation
    end
    assert_equal "applied", result.status, result.error_message
    data = build_report
    assert_equal 1, data.dig(:metrics, :future_orders)
    assert_equal 1, data.dig(:metrics, :opportunity_orders)
    assert_equal 0, data.dig(:metrics, :recommendation_sales)
    assert_equal 0, data.dig(:metrics, :recovered_customers)
    assert_equal 0, data.dig(:metrics, :opportunity_revenue)
  end

  test "sólo administración de la empresa ve el informe" do
    login(@driver)
    get admin_intelligent_reports_path
    assert_redirected_to driver_today_path
    other = Company.create!(name: "Otra agua", province_name: "Buenos Aires", business_type: "water_delivery",
      water_price_20l: 1000, water_price_12l: 600)
    other_admin = other.users.create!(name: "Otra admin", email_address: "informe-other@test.com", password: "password123", role: "admin")
    login(other_admin)
    get admin_intelligent_reports_path(date: @date)
    assert_response :success
    assert_equal other.id, IntelligentReport.last.company_id
    assert_select "body", text: /Informe inteligente/
  end

  test "perfil general no habilita informes ni correo de agua" do
    general = Company.create!(name: "Reparto general", province_name: "Buenos Aires", business_type: "general_delivery")
    admin = general.users.create!(name: "Admin general", email_address: "report-general@test.com", password: "password123", role: "admin")
    login(admin)
    get admin_intelligent_reports_path
    assert_response :not_found
    assert_not general.update(report_email_enabled: true, report_email_recipients: [ admin.email_address ])
  end

  test "cobro independiente reduce deuda sin crear ventas ni visitas" do
    @company.water_account_entries.create!(customer: @customer, actor: @admin, kind: "opening", amount: 4000,
      created_at: (@date - 1.day).noon)
    payment = @company.water_payments.create!(customer: @customer, actor: @driver, amount: 1000,
      method: "cash", status: "confirmed", source: "driver", received_at: @date.noon)
    @company.water_account_entries.create!(customer: @customer, payment: payment, actor: @driver,
      kind: "payment", amount: -1000)
    data = build_report
    assert_equal 0, data.dig(:metrics, :sales)
    assert_equal 1000, data.dig(:metrics, :cash)
    assert_equal 1000, data.dig(:metrics, :independent_collections)
    assert_equal 1000, data.dig(:metrics, :prior_debt_collections)
    assert_equal 3000, data.dig(:metrics, :debt_end)
    assert_equal 0, data.dig(:metrics, :visits)
  end

  test "sólo compara jornadas equivalentes cuando hay dos antecedentes" do
    [ 14, 7, 0 ].each do |days|
      date = @date - days.days
      route = @company.delivery_routes.create!(driver: @driver, scheduled_date: date, status: "completed")
      @company.stops.create!(customer: @customer, delivery_route: route, scheduled_date: date,
        status: "no_purchase", water_unit_price_20l: 1000, water_unit_price_12l: 600)
    end
    data = build_report
    assert_equal 2, data.dig(:comparison, :periods)
    assert_equal 0, data.dig(:comparison, :sales_average)
  end

  test "configuración de correo sólo admite administradores activos" do
    login(@admin)
    patch admin_settings_path, params: { company: { report_email_enabled: "1", report_email_recipients: [ @driver.email_address ],
      report_email_days: [ "1" ] } }
    assert_response :unprocessable_entity
    patch admin_settings_path, params: { company: { report_email_enabled: "1", report_email_recipients: [ @admin.email_address ],
      report_email_days: [ "1" ] } }
    assert_redirected_to admin_settings_path
    assert_equal [ @admin.email_address ], @company.reload.report_email_recipients
  end

  test "operaciones ya conciliadas no generan alertas pendientes" do
    operation = @company.sync_operations.create!(user: @driver, operation_id: SecureRandom.uuid,
      action: "create_sale", status: "rejected", processed_at: @date.noon)
    assert_equal 1, build_report.dig(:metrics, :unresolved_operations)
    operation.update!(resolved_at: Time.current, resolution_decision: "dismissed")
    data = build_report
    assert_equal 0, data.dig(:metrics, :unresolved_operations)
    assert_empty data[:alerts]
  end

  test "rendición con diferencia genera una acción concreta" do
    route = @company.delivery_routes.create!(driver: @driver, scheduled_date: @date, status: "completed")
    @company.stops.create!(customer: @customer, delivery_route: route, scheduled_date: @date,
      status: "no_purchase", water_unit_price_20l: 1000, water_unit_price_12l: 600)
    @company.route_reconciliations.create!(delivery_route: route, confirmed_by: @admin,
      expected_cash: 1000, counted_cash: 900, difference: -100, collected_total: 1000,
      reason: "Diferencia informada", confirmed_at: Time.current)
    data = build_report
    assert_equal 1, data.dig(:metrics, :cash_difference_count)
    assert data[:alerts].any? { |item| item[:target] == "reconciliations" }
  end

  test "resumen semanal usa saldo final y no suma saldos diarios" do
    start = (Time.current.in_time_zone(@company.time_zone).to_date - 1.week).beginning_of_week(:monday)
    @company.water_account_entries.create!(customer: @customer, actor: @admin, kind: "opening", amount: 4000,
      created_at: (start - 1.day).noon)
    payment = @company.water_payments.create!(customer: @customer, actor: @driver, amount: 1000,
      method: "cash", status: "confirmed", source: "driver", received_at: (start + 2.days).noon)
    @company.water_account_entries.create!(customer: @customer, payment: payment, actor: @driver,
      kind: "payment", amount: -1000)
    data = IntelligentReports::Build.new(company: @company, from: start, to: start + 6.days, kind: "weekly").call
    assert_equal 4000, data.dig(:metrics, :debt_start)
    assert_equal 3000, data.dig(:metrics, :debt_end)
    assert_equal 1000, data.dig(:metrics, :prior_debt_collections)
  end

  test "muestra pedidos próximos sin contarlos como ventas realizadas" do
    stop = @company.stops.create!(customer: @customer, scheduled_date: @date + 3.days,
      water_planned_20l: 2, water_unit_price_20l: 1000, water_unit_price_12l: 600)
    @company.sync_operations.create!(user: @driver, operation_id: SecureRandom.uuid,
      action: "create_order", status: "applied", stop: stop, processed_at: Time.current)
    data = build_report
    assert_equal 0, data.dig(:metrics, :sales)
    assert_equal @customer.id, data.fetch(:upcoming_orders).first.fetch(:customer_id)
  end

  test "una visita fallida no cuenta como cliente atendido" do
    route = @company.delivery_routes.create!(driver: @driver, scheduled_date: @date, status: "completed")
    @company.stops.create!(customer: @customer, delivery_route: route, scheduled_date: @date,
      status: "not_delivered", water_unit_price_20l: 1000, water_unit_price_12l: 600)
    data = build_report
    assert_equal 0, data.dig(:metrics, :served)
    assert_equal 1, data.dig(:metrics, :failed)
  end

  test "envío programado una sola vez por período y sólo a administradores autorizados" do
    ActionMailer::Base.deliveries.clear
    local_now = Time.current.in_time_zone(@company.time_zone)
    @company.update!(report_email_enabled: true, report_email_hour: local_now.hour,
      report_email_days: [ local_now.to_date.cwday ], report_email_recipients: [ @admin.email_address ])
    SendIntelligentReportsJob.perform_now(Time.current)
    SendIntelligentReportsJob.perform_now(Time.current)
    assert_equal 1, ActionMailer::Base.deliveries.size
    assert_equal [ @admin.email_address ], ActionMailer::Base.deliveries.last.to
    assert @company.intelligent_reports.last.sent_at
  ensure
    ActionMailer::Base.deliveries.clear
  end

  private

  def build_report
    IntelligentReports::Build.new(company: @company, from: @date, to: @date, kind: "daily").call
  end

  def login(user)
    post session_path, params: { email_address: user.email_address, password: "password123" }
  end
end
