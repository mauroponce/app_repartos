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

  test "resumen prioriza indicadores y pendientes y conserva desgloses cerrados" do
    login(@admin)
    get admin_intelligent_reports_path(kind: "daily", date: @date)
    assert_response :success
    assert_select ".analysis-kpi", 4
    assert_select ".analysis-attention-card h2", text: "Qué necesita atención"
    assert_select ".analysis-detail-group:not([open])", 5
    assert_select ".analysis-detail-group summary", text: /Ventas y productos/
    assert_select ".analysis-detail-group summary", text: /Cobranzas y cuenta corriente/
    assert_select "a[href*='.csv']", text: "Exportar CSV"
  end

  test "atención muestra saldos desconocidos y caída de consumo con enlaces filtrados" do
    @company.update!(commercial_suggestions_enabled: true)
    @company.customers.create!(name: "Saldo pendiente", street: "Rivadavia", locality: @customer.locality,
      water_account_opening_known: false)
    @company.commercial_opportunities.create!(customer: @customer, key: "consumo-en-baja", kind: "decline",
      status: "pending", source_signature: "baja-registrada", explanation: "Compró menos",
      suggested_action: "Consultar", generated_at: @date.noon)
    login(@admin)
    get admin_intelligent_reports_path(kind: "daily", date: @date)
    assert_response :success
    assert_select "a[href='#{admin_customers_path(account: 'pending')}']", text: /Saldos iniciales por confirmar/
    assert_select "a[href*='detail=decline']", text: /Clientes cuyo consumo disminuyó/
    assert_select ".analysis-kpi", text: /1 saldo inicial sin confirmar/
    get admin_intelligent_reports_path(kind: "daily", date: @date, detail: "decline"), headers: { "Turbo-Frame" => "drawer" }
    assert_response :success
    assert_select "turbo-frame#drawer", text: /Compró menos/
  end

  test "selector inicia en semana y permite consultar un mes completo" do
    login(@admin)
    get admin_intelligent_reports_path
    assert_response :success
    today = Time.current.in_time_zone(@company.time_zone).to_date
    assert @company.intelligent_reports.exists?(period_kind: "weekly", period_start: today.beginning_of_week(:monday))
    get admin_intelligent_reports_path(section: "routes")
    assert_response :success

    date = today.prev_month
    get admin_intelligent_reports_path(kind: "monthly", date: date.iso8601)
    assert_response :success
    report = @company.intelligent_reports.find_by!(period_kind: "monthly", period_start: date.beginning_of_month)
    assert_equal date.end_of_month, report.period_end
    assert_nil report.snapshot["comparison"]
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

  test "perfil general muestra reparto sin indicadores de agua ni correo de agua" do
    general = Company.create!(name: "Reparto general", province_name: "Buenos Aires", business_type: "general_delivery")
    admin = general.users.create!(name: "Admin general", email_address: "report-general@test.com", password: "password123", role: "admin")
    login(admin)
    get admin_intelligent_reports_path
    assert_response :success
    assert_select "h2", text: "Movimientos de envases retornables", count: 0
    assert_select "body", text: /El perfil no registra ventas/
    assert_select ".analysis-attention-card", text: /No hay pendientes conocidos/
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

  test "compara con la jornada anterior completa y no con promedios de otras semanas" do
    [ 1, 0 ].each do |days|
      date = @date - days.days
      route = @company.delivery_routes.create!(driver: @driver, scheduled_date: date, status: "completed")
      @company.stops.create!(customer: @customer, delivery_route: route, scheduled_date: date,
        status: "no_purchase", water_unit_price_20l: 1000, water_unit_price_12l: 600)
    end
    data = build_report
    assert_equal 1, data.dig(:comparison, :periods)
    assert_equal 0, data.dig(:comparison, :sales_average)
  end

  test "configuración de correo sólo admite administradores activos" do
    @company.update!(depot_street: "Mitre", depot_locality: @customer.locality)
    super_admin = User.create!(name: "Soporte", email_address: "report-super@test.com", password: "password123", role: "super_admin")
    login(super_admin)
    patch super_admin_company_path(@company), params: { company: { report_email_enabled: "1", report_email_recipients: [ @driver.email_address ],
      report_email_days: [ "1" ] } }
    assert_response :unprocessable_entity
    patch super_admin_company_path(@company), params: { company: { report_email_enabled: "1", report_email_recipients: [ @admin.email_address ],
      report_email_days: [ "1" ] } }
    assert_redirected_to super_admin_companies_path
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

  test "detalle de deuda al cierre ordena importes históricos de mayor a menor" do
    second = @company.customers.create!(name: "Mayor deuda", street: "Alsina", locality: @customer.locality,
      water_account_opening_known: true)
    @company.water_account_entries.create!(customer: @customer, actor: @admin, kind: "opening", amount: 100, created_at: @date.noon)
    @company.water_account_entries.create!(customer: second, actor: @admin, kind: "opening", amount: 500, created_at: @date.noon)
    source = IntelligentReports::Source.new(company: @company, from: @date, to: @date)
    detail = IntelligentReports::Details.new(source: source, key: "debt").call
    assert_equal [ second.id, @customer.id ], detail.rows.map { |row| row[:id] }
    assert_equal [ 500, 100 ], detail.rows.map { |row| row[:cells].last[:money] }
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
    @company.intelligent_reports.create!(period_kind: "daily", period_start: local_now.to_date, period_end: local_now.to_date)
    SendIntelligentReportsJob.perform_now(Time.current)
    SendIntelligentReportsJob.perform_now(Time.current)
    assert_equal 1, ActionMailer::Base.deliveries.size
    assert_equal [ @admin.email_address ], ActionMailer::Base.deliveries.last.to
    assert @company.intelligent_reports.last.sent_at
  ensure
    ActionMailer::Base.deliveries.clear
  end

  test "meses completos comparan contra el mes calendario anterior" do
    [ Date.new(2026, 10, 15), Date.new(2026, 11, 15) ].each { |date| recorded_sale(date: date) }
    data = IntelligentReports::Build.new(company: @company, from: Date.new(2026, 11, 1), to: Date.new(2026, 11, 30), kind: "monthly").call
    assert_equal "2026-10-01", data.dig(:comparison, :from)
    assert_equal "2026-10-31", data.dig(:comparison, :to)
    assert_equal 1000, data.dig(:comparison, :sales_average)
    assert_equal 30, data[:series].size
  end

  test "corrección tardía refresca el mes de la visita y sus desgloses" do
    date = Date.new(2026, 11, 15)
    stop = recorded_sale(date: date)
    report = @company.intelligent_reports.create!(period_kind: "monthly", period_start: date.beginning_of_month, period_end: date.end_of_month)
    report.refresh!
    @company.water_account_entries.create!(customer: @customer, stop: stop, actor: @admin, kind: "adjustment", amount: -400, reason: "Corrección de venta")
    RefreshIntelligentReportsJob.perform_now(@company.id, date)
    assert_equal 600, report.reload.snapshot.dig("metrics", "sales").to_d
    assert_equal 600, report.snapshot.fetch("series").find { |row| row["date"] == date.iso8601 }["sales"].to_d
    assert_equal 600, report.snapshot.fetch("drivers").first["sales"].to_d
  end

  test "períodos abiertos y visitas pendientes suspenden comparaciones" do
    recorded_sale(date: @date - 1.day)
    stop = recorded_sale
    stop.delivery_route.update!(status: "published")
    assert_nil build_report[:comparison]
    assert build_report[:preliminary]
  end

  test "repasos son un subconjunto de las visitas pendientes" do
    route = @company.delivery_routes.create!(driver: @driver, scheduled_date: @date, status: "published")
    @company.stops.create!(customer: @customer, delivery_route: route, scheduled_date: @date,
      postponed_at: @date.noon, postponement_count: 1)
    data = build_report
    assert_equal 1, data.dig(:metrics, :visits)
    assert_equal 1, data.dig(:metrics, :pending_visits)
    assert_equal 1, data.dig(:metrics, :repasses)
    assert_equal 0, data.dig(:metrics, :closed_visits)
    assert_equal 1, data[:attention].find { |item| item[:key] == "pending" }[:count]
  end

  test "venta espontánea se suma a ventas sin inflar la planificación" do
    first = recorded_sale
    second = recorded_sale(route: first.delivery_route)
    @company.sync_operations.create!(user: @driver, operation_id: SecureRandom.uuid, action: "create_sale",
      status: "applied", stop: second, processed_at: @date.noon)
    data = build_report
    assert_equal 2000, data.dig(:metrics, :sales)
    assert_equal 1, data.dig(:metrics, :visits)
    assert_equal 1, data.dig(:metrics, :closed_visits)
    assert_equal 1, data.dig(:metrics, :spontaneous_sales)
  end

  test "transferencia pendiente tiene detalle real y no integra cobros confirmados" do
    payment = @company.water_payments.create!(customer: @customer, actor: @driver, amount: 700,
      method: "transfer", status: "pending", source: "driver", received_at: @date.noon)
    data = build_report
    assert_equal 0, data.dig(:metrics, :collections)
    assert_equal 700, data.dig(:metrics, :transfers_pending)
    assert_equal 1, data[:attention].find { |item| item[:key] == "transfers" }[:count]
    login(@admin)
    get admin_intelligent_reports_path(kind: "daily", date: @date, detail: "transfers"), headers: { "Turbo-Frame" => "drawer" }
    assert_response :success
    assert_select "a[href=?]", history_admin_customer_path(payment.customer_id)
    payment.update!(status: "confirmed", reviewed_by: @admin, reviewed_at: Time.current)
    assert_not build_report[:attention].any? { |item| item[:key] == "transfers" }
  end

  test "cobros usan la fecha local de la empresa incluso cerca de medianoche UTC" do
    @company.water_payments.create!(customer: @customer, actor: @driver, amount: 200, method: "cash",
      status: "confirmed", source: "driver", received_at: (@date + 1.day).in_time_zone("UTC").change(hour: 1))
    data = build_report
    assert_equal 200, data.dig(:metrics, :collections)
    assert_equal 200, data[:series].first[:collections]
  end

  test "saldo desconocido y precio desconocido no se convierten en cero" do
    stop = recorded_sale
    @customer.update!(water_account_opening_known: false)
    stop.stop_product_lines.where("delivered_quantity > 0").update_all(unit_price: nil)
    data = build_report
    assert_equal 0, data.dig(:metrics, :debt_end)
    assert_equal 1, data.dig(:metrics, :debt_unknown_customers)
    assert_nil data[:product_rows].first[:amount]
  end

  test "envases muestran devoluciones de la visita sin sumar saldos de clientes" do
    stop = recorded_sale(quantity: 2)
    stop.update!(water_returned_20l: 1)
    data = build_report
    row = data[:containers].find { |item| item[:net] == 1 }
    assert_equal 2, row[:delivered]
    assert_equal 1, row[:returned]
    assert_equal 1, row[:net]
  end

  test "CSV y detalles respetan empresa y exportan correcciones sin duplicar cobros independientes" do
    recorded_sale
    other = Company.create!(name: "Ajena CSV", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 1000, water_price_12l: 600)
    locality = @customer.locality
    other.customers.create!(name: "SECRETO OTRA EMPRESA", street: "Otra", locality: locality)
    @customer.update!(name: "=Cliente con fórmula")
    @company.water_payments.create!(customer: @customer, actor: @driver, amount: 300, method: "cash", status: "confirmed", source: "driver", received_at: @date.noon)
    login(@admin)
    get admin_intelligent_reports_path(kind: "daily", date: @date, format: :csv)
    assert_response :success
    assert_includes response.media_type, "text/csv"
    assert_includes response.body, "'=Cliente con fórmula"
    assert_not_includes response.body, "SECRETO OTRA EMPRESA"
    assert_equal 1, response.body.lines.count { |line| line.start_with?("Cobranza independiente;") }
    get admin_intelligent_reports_path(kind: "daily", date: @date, detail: "sales")
    assert_response :success
    assert_not_includes response.body, "SECRETO OTRA EMPRESA"
    get admin_intelligent_reports_path(kind: "daily", date: @date, detail: "no_existe")
    assert_response :not_found
    login(@driver)
    get admin_intelligent_reports_path(kind: "daily", date: @date, format: :csv)
    assert_redirected_to driver_today_path
  end

  test "CSV distingue visita realizada de una venta sin importe" do
    route = @company.delivery_routes.create!(driver: @driver, scheduled_date: @date, status: "completed")
    stop = @company.stops.create!(customer: @customer, delivery_route: route, scheduled_date: @date,
      status: "visited", water_planned_20l: 2, water_unit_price_20l: 1000)
    login(@admin)
    get admin_intelligent_reports_path(kind: "daily", date: @date, format: :csv)
    assert_response :success
    row = CSV.parse(response.body, col_sep: ";").find { |item| item[0] == "Visita" && item[2] == stop.id.to_s }
    assert_equal "Visita realizada", row[4]
    assert_equal "No informado", row[5]
  end

  test "mes bisiesto y semana que cruza meses conservan límites calendario" do
    travel_to Time.utc(2028, 2, 29, 15) do
      login(@admin)
      get admin_intelligent_reports_path(kind: "monthly", date: "2028-02-15")
      assert_response :success
      report = @company.intelligent_reports.find_by!(period_kind: "monthly")
      assert_equal Date.new(2028, 2, 1), report.period_start
      assert_equal Date.new(2028, 2, 29), report.period_end
      get admin_intelligent_reports_path(kind: "weekly", date: "2028-02-29")
      assert_response :success
      report = @company.intelligent_reports.find_by!(period_kind: "weekly")
      assert_equal Date.new(2028, 2, 28), report.period_start
      assert_equal Date.new(2028, 3, 5), report.period_end
    end
  end

  test "semanas completas comparan con la semana inmediatamente anterior" do
    start = (Time.current.in_time_zone(@company.time_zone).to_date - 1.week).beginning_of_week(:monday)
    recorded_sale(date: start + 2.days)
    recorded_sale(date: start - 5.days)
    data = IntelligentReports::Build.new(company: @company, from: start, to: start + 6.days, kind: "weekly").call
    assert_equal (start - 7.days).iso8601, data.dig(:comparison, :from)
    assert_equal (start - 1.day).iso8601, data.dig(:comparison, :to)
  end

  test "detalle de cobros por repartidor conserva pagos recibidos después de su jornada" do
    stop = recorded_sale(date: @date - 7.days)
    @company.water_payments.create!(customer: @customer, actor: @driver, delivery_route: stop.delivery_route,
      stop: stop, amount: 450, method: "cash", status: "confirmed", source: "office", received_at: @date.noon)
    data = build_report
    assert_equal 450, data[:drivers].find { |row| row[:id] == @driver.id }[:collections]
    source = IntelligentReports::Source.new(company: @company, from: @date, to: @date)
    details = IntelligentReports::Details.new(source: source, key: "collections", driver_id: @driver.id, driver_filter: true).call
    assert_equal 1, details.total
    assert_equal 450, details.rows.first[:cells].last[:money]
  end

  test "los desgloses de recuperación reutilizan los resultados del motor comercial" do
    @company.update!(commercial_suggestions_enabled: true)
    stop = recorded_sale
    @company.commercial_opportunities.create!(customer: @customer, key: "recuperacion-detalle", kind: "lapsed",
      status: "converted", source_signature: "compra-recuperada", explanation: "Sin compra reciente", suggested_action: "Consultar",
      generated_at: @date.noon, result_stop: stop, result_action: "close_stop")
    source = IntelligentReports::Source.new(company: @company, from: @date, to: @date)
    recovered = IntelligentReports::Details.new(source: source, key: "recovered").call
    sales = IntelligentReports::Details.new(source: source, key: "opportunity_sales").call
    assert_equal 1, recovered.total
    assert_equal @customer.id, recovered.rows.first[:id]
    assert_equal 1, sales.total
    assert_equal stop.id, sales.rows.first[:id]
  end

  test "alta offline tardía no cuenta como cliente nuevo en dos períodos distintos" do
    @customer.update!(created_by: @driver)
    @company.sync_operations.create!(user: @driver, operation_id: SecureRandom.uuid, action: "create_customer", status: "applied",
      customer: @customer, client_recorded_at: @date.noon, processed_at: Time.current)
    assert_equal 1, build_report.dig(:metrics, :new_customers)
    today = Time.current.in_time_zone(@company.time_zone).to_date
    data = IntelligentReports::Build.new(company: @company, from: today, to: today, kind: "daily").call
    assert_equal 0, data.dig(:metrics, :new_customers)
  end

  test "reparto general muestra sólo cobros registrados sin inventar ventas ni deuda" do
    company = Company.create!(name: "Logística general", province_name: "Buenos Aires", business_type: "general_delivery")
    driver = company.users.create!(name: "Repartidor general", email_address: "general-analizar@test.com", password: "password123", role: "driver")
    customer = company.customers.create!(name: "Entrega general", street: "Mitre", locality: @customer.locality)
    route = company.delivery_routes.create!(driver: driver, scheduled_date: @date, status: "completed")
    company.stops.create!(customer: customer, delivery_route: route, scheduled_date: @date, status: "delivered",
      amount_to_collect: 2000, collected_amount: 1250, payment_method: "cash")
    data = IntelligentReports::Build.new(company: company, from: @date, to: @date, kind: "daily").call
    assert_nil data.dig(:metrics, :sales)
    assert_nil data.dig(:metrics, :debt_end)
    assert_equal 1250, data.dig(:metrics, :collections)
    assert_empty data[:containers]
    assert_empty data[:product_rows]
    source = IntelligentReports::Source.new(company: company, from: @date, to: @date)
    details = IntelligentReports::Details.new(source: source, key: "collections").call
    assert_equal 1, details.total
    assert_equal 1250, details.rows.first[:cells].last[:money]
  end

  test "diferencias de carga documentadas permanecen tras desactivar el control" do
    stop = recorded_sale
    @company.update!(load_control_mode: "informative")
    @company.route_reconciliations.create!(delivery_route: stop.delivery_route, confirmed_by: @admin,
      expected_cash: 0, counted_cash: 0, difference: 0, collected_total: 0, confirmed_at: Time.current,
      load_snapshot: { differences: [ { item: "Envase", difference: -1 } ], reason: "Faltante documentado" })
    data = build_report
    assert_equal 1, data.dig(:metrics, :load_differences)
    assert_equal 0, data.dig(:metrics, :unreconciled_routes)
    assert data[:attention].any? { |item| item[:key] == "differences" }
    assert_not data[:attention].any? { |item| item[:key] == "reconciliations" }
    @company.update!(load_control_mode: "off")
    data = build_report
    assert_equal 1, data.dig(:metrics, :load_differences)
    assert data[:attention].any? { |item| item[:key] == "differences" }
    assert_equal 1, IntelligentReports::Source.new(company: @company, from: @date, to: @date).differences.count
  end

  test "rendición sin control no inventa conteo al habilitarlo después" do
    stop = recorded_sale
    @company.route_reconciliations.create!(delivery_route: stop.delivery_route, confirmed_by: @admin,
      expected_cash: 0, counted_cash: 0, difference: 0, collected_total: 0, confirmed_at: Time.current,
      load_snapshot: {})
    @company.update!(load_control_mode: "informative")
    login(@admin)
    get reconciliation_admin_delivery_route_path(stop.delivery_route)
    assert_response :success
    assert_select "body", text: /Esta jornada no tiene un conteo de carga registrado/
    assert_select "body", text: /Carga de la ruta/, count: 0
    assert_equal 0, build_report.dig(:metrics, :load_differences)
  end

  private

  def recorded_sale(date: @date, route: nil, quantity: 1)
    route ||= @company.delivery_routes.create!(driver: @driver, scheduled_date: date, status: "completed")
    stop = @company.stops.create!(customer: @customer, delivery_route: route, scheduled_date: date, status: "delivered",
      water_planned_20l: quantity, water_delivered_20l: quantity, water_unit_price_20l: 1000, water_unit_price_12l: 600)
    Water::RecordSale.new(stop: stop, actor: @driver).call
    stop
  end

  def build_report
    IntelligentReports::Build.new(company: @company, from: @date, to: @date, kind: "daily").call
  end

  def login(user)
    post session_path, params: { email_address: user.email_address, password: "password123" }
  end
end
