require "test_helper"

class Water::AccountTest < ActiveSupport::TestCase
  setup do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Cuenta Agua")
    @company = Company.create!(name: "Cuenta Agua", province_name: "Buenos Aires",
      business_type: "water_delivery", water_price_20l: 5000, water_price_12l: 3000)
    assert @company.incident_causes.exists?(code: "short", name: "Faltaron bidones")
    @admin = @company.users.create!(name: "Admin", email_address: "account-admin@test.com",
      password: "Password123!", role: "admin")
    @driver = @company.users.create!(name: "Driver", email_address: "account-driver@test.com",
      password: "Password123!", role: "driver")
    @customer = @company.customers.create!(name: "Cliente", street: "Mitre", locality: locality)
    route = @company.delivery_routes.create!(scheduled_date: Date.current, driver: @driver, status: "published")
    @stop = @company.stops.create!(scheduled_date: Date.current, customer: @customer, delivery_route: route,
      status: "delivered", water_planned_20l: 2, water_delivered_20l: 2, water_unit_price_20l: 5000)
  end

  test "sale, cash and transfer confirmation affect balance once" do
    Water::RecordSale.new(stop: @stop, actor: @driver).call
    assert_equal 10_000, @customer.water_account_balance

    cash = Water::RecordPayment.new(customer: @customer, stop: @stop, actor: @driver,
      amount: "3000.00", method: "cash", source: "driver").call
    transfer = Water::RecordPayment.new(customer: @customer, stop: @stop, actor: @driver,
      amount: "7000.00", method: "transfer", source: "driver").call
    assert_equal "confirmed", cash.status
    assert_equal "pending", transfer.status
    assert_equal 7_000, @customer.water_account_balance
    assert_equal 0, @customer.water_projected_balance

    Water::ReviewTransfer.new(payment: transfer, reviewer: @admin, decision: "confirmed").call
    Water::ReviewTransfer.new(payment: transfer, reviewer: @admin, decision: "confirmed").call
    assert_equal 0, @customer.water_account_balance
    assert_equal 1, @customer.water_account_entries.where(payment: transfer).count
    assert_equal 3_000, @customer.water_payments.where(method: "cash", source: "driver").sum(:amount)
  end

  test "transfer reviews broadcast after commit and survive delivery failures" do
    %w[confirmed rejected].each do |decision|
      transfer = Water::RecordPayment.new(customer: @customer, stop: @stop, actor: @driver,
        amount: "100", method: "transfer", source: "driver").call
      calls = []
      broadcaster = Object.new
      broadcaster.define_singleton_method(:call) { calls << :sent; raise "Cable caído" }
      original_callback = ActiveRecord.method(:after_all_transactions_commit)
      ActiveRecord.define_singleton_method(:after_all_transactions_commit) { |&block| block.call }
      DriverSync::BroadcastTrackingUpdate.define_singleton_method(:new) { |**_args| broadcaster }
      begin
        Water::ReviewTransfer.new(payment: transfer, reviewer: @admin, decision: decision, reason: "No figura").call
      ensure
        ActiveRecord.define_singleton_method(:after_all_transactions_commit, original_callback)
        DriverSync::BroadcastTrackingUpdate.singleton_class.remove_method(:new)
      end
      assert_equal decision, transfer.reload.status
      assert_equal [ :sent ], calls
      assert_equal(decision == "confirmed" ? 1 : 0, @customer.water_account_entries.where(payment: transfer).count)
    end
  end

  test "broadcast failure does not undo a water incident" do
    @stop.update!(status: "pending")
    broadcaster = Object.new
    broadcaster.define_singleton_method(:call) { raise "Cable caído" }
    callback = ActiveRecord.method(:after_all_transactions_commit)
    ActiveRecord.define_singleton_method(:after_all_transactions_commit) { |&block| block.call }
    DriverSync::BroadcastTrackingUpdate.define_singleton_method(:new) { |**_args| broadcaster }
    begin
      result = Incidents::ReportWaterIncident.new(company: @company, actor: @admin, params: {
        delivery_route_id: @stop.delivery_route_id, stop_id: @stop.id,
        incident_cause_id: @company.incident_causes.find_by!(code: "absent").id
      }).call
      assert result.success?, result.error
      assert result.incident.persisted?
    ensure
      ActiveRecord.define_singleton_method(:after_all_transactions_commit, callback)
      DriverSync::BroadcastTrackingUpdate.singleton_class.remove_method(:new)
    end
  end

  test "advance leaves customer credit after smaller sale" do
    Water::RecordPayment.new(customer: @customer, actor: @admin,
      amount: 10_000, method: "cash", source: "office").call
    @stop.update!(water_delivered_20l: 1)
    Water::RecordSale.new(stop: @stop, actor: @driver).call
    assert_equal(-5_000, @customer.water_account_balance)
  end

  test "office payment request key prevents duplicate credits" do
    request_id = SecureRandom.uuid
    args = { customer: @customer, actor: @admin, amount: "1250.50",
      method: "cash", source: "office", office_request_id: request_id }
    first = Water::RecordPayment.new(**args).call
    replay = Water::RecordPayment.new(**args).call
    assert_equal first.id, replay.id
    assert_equal 1, @customer.water_payments.count
    assert_equal BigDecimal("-1250.50"), @customer.water_account_balance
    assert_raises(Water::RecordPayment::InvalidPayment) do
      Water::RecordPayment.new(**args.merge(amount: "1300")).call
    end
  end

  test "office payment keeps declared date and rejects future dates" do
    payment = Water::RecordPayment.new(customer: @customer, actor: @admin,
      amount: "100", method: "transfer", source: "office",
      received_on: (Date.current - 1.day).iso8601).call
    assert_equal Date.current - 1.day, payment.received_at.to_date
    assert_equal "pending", payment.status
    assert_raises(Water::RecordPayment::InvalidPayment) do
      Water::RecordPayment.new(customer: @customer, actor: @admin,
        amount: "100", method: "cash", source: "office",
        received_on: (Date.current + 1.day).iso8601).call
    end
  end

  test "motivated account adjustment is immutable and idempotent" do
    request_id = SecureRandom.uuid
    args = { customer: @customer, actor: @admin, amount: "1500.25",
      direction: "credit", reason: "Devolución de saldo autorizada",
      office_request_id: request_id }
    first = Water::AdjustAccount.new(**args).call
    replay = Water::AdjustAccount.new(**args).call
    assert_equal first.id, replay.id
    assert_equal BigDecimal("-1500.25"), @customer.water_account_balance
    assert_equal 1, @customer.water_account_entries.count
    assert_not first.update(amount: 0)
    assert_raises(Water::AdjustAccount::InvalidAdjustment) do
      Water::AdjustAccount.new(**args.merge(amount: "2000")).call
    end
  end

  test "manual retry after absence carries water estimate without remito or old payment" do
    @stop.update!(status: "pending", water_delivered_20l: 0, amount_to_collect: 10_000)
    result = DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: SecureRandom.uuid, action: "close_stop", payload: {
        stop_id: @stop.id, payload_version: 2, water_visit_version: @stop.water_visit_version, status: "not_delivered",
        failure_reason: "absent", payments: {}
      }
    }).call
    assert_equal "applied", result.operation.status, result.operation.error_message
    incident = @company.incidents.find_by!(stop: @stop)
    retry_result = Incidents::RescheduleStop.new(incident: incident, actor: @admin,
      target_date: @stop.scheduled_date + 1.day).call
    assert retry_result.success?, retry_result.error
    retry_stop = retry_result.stop
    assert_equal 2, retry_stop.water_planned_20l
    assert_equal 10_000, retry_stop.amount_to_collect
    assert_nil retry_stop.remito_number
    assert_equal "manual", retry_stop.water_plan_source
    assert_equal 0, retry_stop.water_account_entries.count
  end

  test "rejected transfer does not credit account" do
    Water::RecordSale.new(stop: @stop, actor: @driver).call
    transfer = Water::RecordPayment.new(customer: @customer, actor: @admin,
      amount: 10_000, method: "transfer", source: "office").call
    Water::ReviewTransfer.new(payment: transfer, reviewer: @admin, decision: "rejected", reason: "No figura").call
    assert_equal 10_000, @customer.water_account_balance
    assert_equal 0, @customer.water_pending_transfers
    assert_nil transfer.account_entry
  end

  test "general company keeps legacy capabilities" do
    generic = Company.new
    assert generic.uses_remitos?
    assert_equal %w[cash transfer check other], generic.allowed_payment_methods
    assert_not generic.customer_account_enabled?
  end

  test "new water company uses vehicles by default and accepts explicit opt out" do
    assert @company.use_vehicles?
    without_vehicles = Company.create!(name: "Agua sin vehículos", province_name: "Buenos Aires",
      business_type: "water_delivery", water_price_20l: 5000, water_price_12l: 3000,
      use_vehicles: false)
    assert_not without_vehicles.use_vehicles?
    assert_not without_vehicles.reload.use_vehicles?
  end

  test "water profile cannot disable water or a size with pending visits" do
    assert @company.water_enabled?
    assert_equal 5, @company.default_service_minutes
    assert @company.use_vehicles?
    assert_equal [ 20, 12 ], @company.water_sizes

    @company.water_enabled = false
    assert_not @company.valid?
    assert_not_empty @company.errors[:water_enabled]
    @company.reload

    @stop.update!(status: "pending", water_delivered_20l: 0)
    @company.water_20l_enabled = false
    assert_not @company.valid?
    assert_not_empty @company.errors[:water_20l_enabled]
  end

  test "business type is immutable after creation" do
    @company.business_type = "general_delivery"
    assert_not @company.valid?
    assert_not_empty @company.errors[:business_type]
  end

  test "driver cannot record another route payment" do
    other_driver = @company.users.create!(name: "Otro", email_address: "other-account-driver@test.com",
      password: "Password123!", role: "driver")
    assert_raises(Water::RecordPayment::InvalidPayment) do
      Water::RecordPayment.new(customer: @customer, stop: @stop, actor: other_driver,
        amount: 100, method: "cash", source: "driver").call
    end
    assert_raises(Water::RecordSale::InvalidSale) do
      Water::RecordSale.new(stop: @stop, actor: other_driver).call
    end
    assert_equal 0, @customer.water_account_entries.count
  end

  test "offline closure records sale cash and pending transfer once" do
    @stop.update!(status: "pending", water_delivered_20l: 0)
    operation_id = SecureRandom.uuid
    params = { operation_id: operation_id, action: "close_stop", payload: {
      stop_id: @stop.id, payload_version: 2, water_visit_version: @stop.water_visit_version, status: "delivered",
      water_delivered_20l: 2, water_returned_20l: 0,
      payments: { cash: "3000", transfer: "7000" }, transfer_reference: "Prueba"
    } }
    first = DriverSync::ProcessOperation.new(user: @driver, params: params).call
    replay = DriverSync::ProcessOperation.new(user: @driver, params: params).call
    assert_equal "applied", first.operation.status, first.operation.error_message
    assert replay.idempotent_replay
    assert_equal 1, @stop.water_account_entries.where(kind: "sale").count
    assert_equal 2, @stop.water_payments.count
    assert_equal 7_000, @customer.water_account_balance
    assert_equal 0, @customer.water_projected_balance
    assert_nil @stop.reload.payment_method
    assert_nil @stop.collected_amount
  end

  test "offline payment keeps operation time and synchronization time separately" do
    @stop.update!(status: "pending", water_delivered_20l: 0)
    recorded_at = 1.day.ago.change(hour: 12)
    params = { operation_id: SecureRandom.uuid, action: "close_stop",
      client_recorded_at: recorded_at.iso8601, payload: {
        stop_id: @stop.id, payload_version: 2, water_visit_version: @stop.water_visit_version,
        status: "delivered", water_delivered_20l: 2, payments: { cash: "3000", transfer: "7000" }
      } }

    result = DriverSync::ProcessOperation.new(user: @driver, params: params).call
    assert_equal "applied", result.operation.status, result.operation.error_message
    payments = @stop.water_payments.order(:method).to_a
    assert_equal 2, payments.size
    payments.each do |payment|
      assert_equal recorded_at.to_i, payment.received_at.to_i
      assert_operator payment.created_at, :>, recorded_at
    end
    transfer = payments.find { |payment| payment.method == "transfer" }
    Water::ReviewTransfer.new(payment: transfer, reviewer: @admin, decision: "confirmed").call
    assert transfer.reload.reviewed_at.present?
    assert_equal recorded_at.to_i, transfer.received_at.to_i
    assert_equal 0, @customer.water_account_balance
    assert_equal 1, @customer.water_account_entries.where(payment: transfer).count
  end

  test "pending transfer requires explicit confirmation before another possible duplicate collection" do
    @stop.update!(status: "pending", water_delivered_20l: 0)
    Water::RecordPayment.new(customer: @customer, actor: @admin,
      amount: 7000, method: "transfer", source: "office").call
    payload = { stop_id: @stop.id, payload_version: 2, water_visit_version: @stop.water_visit_version,
      status: "delivered", water_delivered_20l: 2, payments: { cash: "10000" } }

    rejected = DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: SecureRandom.uuid, action: "close_stop", payload: payload
    }).call
    assert_equal "rejected", rejected.operation.status
    assert_match(/posible cobro duplicado/, rejected.operation.error_message)
    assert_equal "pending", @stop.reload.status
    assert_equal 0, @stop.water_payments.count

    accepted = DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: SecureRandom.uuid, action: "close_stop",
      payload: payload.merge(overpayment_confirmed: true, overpayment_reason: "Cliente confirma segundo pago")
    }).call
    assert_equal "applied", accepted.operation.status, accepted.operation.error_message
    assert_equal 1, @stop.water_payments.count
    assert_equal 0, @customer.water_account_balance
    assert_equal(-7000, @customer.water_projected_balance)
  end

  test "old offline payload is rejected without altering visit" do
    @stop.update!(status: "pending", water_delivered_20l: 0)
    result = DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: SecureRandom.uuid, action: "close_stop",
      payload: { stop_id: @stop.id, status: "delivered", water_delivered_20l: 2 }
    }).call
    assert_equal "rejected", result.operation.status
    assert_equal "pending", @stop.reload.status
    assert_equal 0, @customer.water_account_entries.count
  end

  test "offline visit with changed server details is retained as conflict" do
    @stop.update!(status: "pending", water_delivered_20l: 0)
    previous_version = @stop.water_visit_version
    @stop.update!(notes: "Cambió la visita")
    result = DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: SecureRandom.uuid, action: "close_stop", payload: {
        stop_id: @stop.id, payload_version: 2, water_visit_version: previous_version,
        status: "delivered", water_delivered_20l: 2, payments: {}
      }
    }).call
    assert_equal "conflict", result.operation.status
    assert_equal "pending", @stop.reload.status
    assert_equal 0, @customer.water_account_entries.count
  end

  test "offline visit conflicts when administration changes customer details" do
    @stop.update!(status: "pending", water_delivered_20l: 0)
    previous_version = @stop.water_visit_version
    @customer.update!(street: "Belgrano")
    result = DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: SecureRandom.uuid, action: "close_stop", payload: {
        stop_id: @stop.id, payload_version: 2, water_visit_version: previous_version,
        status: "delivered", water_delivered_20l: 2, payments: { cash: "10000" }
      }
    }).call
    assert_equal "conflict", result.operation.status
    assert_equal "pending", @stop.reload.status
    assert_equal 0, @stop.water_payments.count
    assert_equal 0, @customer.water_account_entries.count
  end

  test "partial confirmed demand creates retry for only pending units" do
    @stop.update!(status: "pending", water_delivered_20l: 0, water_demand_confirmed: true)
    retry_date = Date.current + 1.day
    result = DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: SecureRandom.uuid, action: "close_stop", payload: {
        stop_id: @stop.id, payload_version: 2, water_visit_version: @stop.water_visit_version, status: "partially_delivered",
        rescheduled_to_date: retry_date.iso8601, water_delivered_20l: 1,
        water_pending_20l: 1, payments: { cash: "5000" }
      }
    }).call
    assert_equal "applied", result.operation.status, result.operation.error_message
    assert_equal 1, @stop.reload.water_pending_20l
    retry_stop = @company.stops.where(scheduled_date: retry_date, customer: @customer).sole
    incident = @company.incidents.find_by!(operation_id: result.operation.operation_id)
    assert_equal retry_stop.id, incident.rescheduled_stop_id
    assert_equal "Faltaron bidones", incident.cause_name
    assert_equal 1, retry_stop.water_planned_20l
    assert_equal 5000, retry_stop.water_unit_price_20l
    assert_equal 0, @customer.water_account_balance
    assert_equal 1, @stop.water_account_entries.where(kind: "sale").count
  end

  test "visit without purchase can collect previous debt and return empties" do
    @customer.water_account_entries.create!(company: @company, kind: "opening", amount: 6000, actor: @admin)
    Water::AdjustBalance.new(customer: @customer, size_liters: 20, new_balance: 1,
      actor: @admin, reason: "Apertura", kind: "initial").call
    @stop.update!(status: "pending", water_delivered_20l: 0)
    result = DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: SecureRandom.uuid, action: "close_stop", payload: {
        stop_id: @stop.id, payload_version: 2, water_visit_version: @stop.water_visit_version, status: "no_purchase",
        water_returned_20l: 1, payments: { cash: "2000" }
      }
    }).call
    assert_equal "applied", result.operation.status, result.operation.error_message
    assert_equal "no_purchase", @stop.reload.status
    assert_equal 0, @customer.reload.water_balance_20l
    assert_equal 4000, @customer.water_account_balance
    assert_equal 0, @stop.water_account_entries.where(kind: "sale").count
  end

  test "excess collection needs an explicit reason" do
    @stop.update!(status: "pending", water_delivered_20l: 0)
    result = DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: SecureRandom.uuid, action: "close_stop", payload: {
        stop_id: @stop.id, payload_version: 2, water_visit_version: @stop.water_visit_version, status: "delivered",
        water_delivered_20l: 2, payments: { cash: "12000" }
      }
    }).call
    assert_equal "rejected", result.operation.status
    assert_equal "pending", @stop.reload.status
    assert_equal 0, @customer.water_account_entries.count
  end

  test "administrative correction preserves sale history and adjusts account and containers" do
    Water::AdjustBalance.new(customer: @customer, size_liters: 20, new_balance: 2,
      actor: @admin, reason: "Apertura", kind: "initial").call
    Water::RecordSale.new(stop: @stop, actor: @driver).call
    Water::CorrectProfileClosure.new(stop: @stop, actor: @admin, reason: "Se verificó una unidad menos",
      status: "delivered", delivered_20l: 1, delivered_12l: 0,
      returned_20l: 0, returned_12l: 0).call
    assert_equal 1, @stop.reload.water_delivered_20l
    assert_equal 1, @customer.reload.water_balance_20l
    assert_equal 5_000, @customer.water_account_balance
    assert_equal %w[sale adjustment], @stop.water_account_entries.order(:id).pluck(:kind)
    assert_equal(-5_000, @stop.water_account_entries.find_by!(kind: "adjustment").amount)
  end
end
