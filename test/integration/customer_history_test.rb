require "test_helper"

class CustomerHistoryTest < ActionDispatch::IntegrationTest
  setup do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Historial Test")
    @company = Company.create!(name: "Historial Test", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 5000, water_price_12l: 3000)
    @admin = @company.users.create!(name: "Admin", email_address: "history-admin@test.com", password: "Password123!", role: "admin")
    @customer = @company.customers.create!(name: "Cliente historial", street: "Mitre", street_number: "123", locality: locality, water_account_opening_known: true)
    post session_path, params: { email_address: @admin.email_address, password: "Password123!" }
  end

  test "historial vacío, saldo conocido y enlace antiguo" do
    get history_admin_customer_path(@customer)
    assert_response :success
    assert_select "body", text: /Todavía no hay movimientos de este cliente/
    assert_select "body", text: /Cuenta al día/
    get admin_water_account_path(@customer)
    assert_redirected_to history_admin_customer_path(@customer)
    get admin_water_accounts_path(filter: "pending")
    assert_redirected_to admin_customers_path(account: "pending")
    get admin_water_accounts_path(filter: "transfers")
    assert_redirected_to admin_customers_path(account: "transfers")
  end

  test "historial pagina visitas y conserva búsqueda al volver" do
    203.times do |i|
      @company.stops.create!(customer: @customer, scheduled_date: Date.current - i.days, status: "no_purchase")
    end
    get history_admin_customer_path(@customer, listing: { q: "Cliente", page: 2 })
    assert_response :success
    assert_select "section[aria-label='Historial del cliente'] details", count: 25
    assert_select "a[href='#{admin_customers_path(q: 'Cliente', page: 2)}']", text: /Volver a Clientes/
    assert_select "a", text: "Siguiente"
    get history_admin_customer_path(@customer, page: 9)
    assert_response :success
    assert_select "section[aria-label='Historial del cliente'] details", count: 3
    assert_select "a", text: "Siguiente", count: 0
  end

  test "transferencia pendiente figura separada y no altera saldo" do
    @customer.water_account_entries.create!(company: @company, actor: @admin, kind: "opening", amount: 100, reason: "Saldo anterior")
    payment = @customer.water_payments.create!(company: @company, actor: @admin, amount: 40, method: "transfer", status: "pending", source: "office", received_at: Time.current)
    get history_admin_customer_path(@customer)
    assert_response :success
    assert_select "body", text: /\$100/
    assert_select "body", text: /\$40 en transferencias por confirmar/
    assert_select "body", text: /Transferencia pendiente/
    assert_equal 100, @customer.water_account_balance
    get admin_customers_path(account: "transfers")
    assert_response :success
    assert_select "a[href=?]", history_admin_customer_path(@customer, listing: { account: "transfers" }), text: /de deuda/
    patch admin_review_water_transfer_path(payment), params: { decision: "confirmed" }
    assert_redirected_to history_admin_customer_path(@customer)
    assert_equal 60, @customer.reload.water_account_balance
  end

  test "repaso y visita conservan referencias sin duplicar importes" do
    stop = @company.stops.create!(customer: @customer, scheduled_date: Date.current, status: "no_purchase")
    @company.sync_operations.create!(user: @admin, operation_id: SecureRandom.uuid, action: "postpone_stop",
      stop: stop, status: "applied", payload: { reason: "Volver por la tarde", suggested_time: "17:00" })
    get history_admin_customer_path(@customer, filter: "visits")
    assert_response :success
    assert_select "section[aria-label='Historial del cliente'] details", count: 2
    assert_select "body", text: /Visita postergada para repaso/
    assert_select "body", text: /Visita sin compra/
  end

  test "historial usa el día argentino para timestamps UTC y conserva la fecha operativa" do
    before_midnight = Time.utc(2026, 12, 11, 2, 59)
    after_midnight = Time.utc(2026, 12, 11, 3, 0)
    visit = @company.stops.create!(customer: @customer, scheduled_date: Date.new(2026, 12, 10), status: "no_purchase", completed_at: after_midnight)
    payment = @customer.water_payments.create!(company: @company, actor: @admin, amount: 10, method: "cash", status: "confirmed", source: "office", received_at: before_midnight)
    entry = @customer.water_account_entries.create!(company: @company, actor: @admin, kind: "adjustment", amount: 5, reason: "Corrección")
    entry.update_columns(created_at: after_midnight)
    repass = @company.sync_operations.create!(user: @admin, operation_id: SecureRandom.uuid, action: "postpone_stop",
      stop: visit, status: "applied", client_recorded_at: before_midnight, processed_at: after_midnight)

    events = Water::CustomerHistory.new(customer: @customer, filter: "all", page: 1).call.events
    assert_equal [ [ "entry", Date.new(2026, 12, 11) ], [ "visit", Date.new(2026, 12, 10) ] ], events.first(2).map { |event| [ event.kind, event.date ] }
    assert_equal [ "payment", "repass" ], events.last(2).map(&:kind).sort
    assert events.last(2).all? { |event| event.date == Date.new(2026, 12, 10) }
    assert_equal [ repass.id, payment.id ].sort, events.select { |event| %w[repass payment].include?(event.kind) }.map { |event| event.record.id }.sort
  end

  test "venta y cobro de la misma visita aparecen una vez cada uno y conservan el saldo" do
    stop = @company.stops.create!(customer: @customer, scheduled_date: Date.current, status: "delivered", completed_at: Time.current)
    @customer.water_account_entries.create!(company: @company, stop: stop, actor: @admin, kind: "sale", amount: 100)
    payment = @customer.water_payments.create!(company: @company, stop: stop, actor: @admin, amount: 40,
      method: "cash", status: "confirmed", source: "office", received_at: Time.current)
    @customer.water_account_entries.create!(company: @company, stop: stop, payment: payment, actor: @admin, kind: "payment", amount: -40)
    get history_admin_customer_path(@customer)
    assert_response :success
    assert_select "section[aria-label='Historial del cliente'] details", count: 2
    assert_select "body", text: /\+\s*\$100/
    assert_select "body", text: /−\s*\$40/
    assert_equal 60, @customer.water_account_balance
  end

  test "no expone el historial de otra empresa" do
    other = Company.create!(name: "Otra agua", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 5000, water_price_12l: 3000)
    stranger = other.customers.create!(name: "Privado", street: "Mitre", locality: @customer.locality)
    get history_admin_customer_path(stranger)
    assert_response :not_found
  end

  test "filtro de deuda actual ordena clientes y vuelve con contexto" do
    second = @company.customers.create!(name: "Deuda mayor", street: "Alsina", locality: @customer.locality, water_account_opening_known: true)
    @customer.water_account_entries.create!(company: @company, actor: @admin, kind: "opening", amount: 100)
    second.water_account_entries.create!(company: @company, actor: @admin, kind: "opening", amount: 500)
    get admin_customers_path(account: "debt", q: "Deuda")
    assert_response :success
    assert_select "body", text: /Filtro aplicado: Clientes con deuda actual/
    assert_select "tbody tr", count: 1
    get admin_customers_path(account: "debt")
    assert_select "tbody tr td:nth-child(2) a" do |links|
      assert_equal [ "Deuda mayor", "Cliente historial" ], links.map(&:text)
    end
    assert_select "a[href=?]", history_admin_customer_path(second, listing: { account: "debt" }), text: /\$500 de deuda/
    get history_admin_customer_path(second, listing: { account: "debt" })
    assert_select "a[href=?]", admin_customers_path(account: "debt"), text: /Volver a Clientes/
  end
end
