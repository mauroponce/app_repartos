require "test_helper"

class DriverSync::ReceiptResolutionConcurrencyTest < ActiveSupport::TestCase
  self.use_transactional_tests = false

  setup do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Comprobantes concurrentes #{SecureRandom.hex(4)}")
    @company = Company.create!(name: "Ensayo comprobantes", province_name: "Buenos Aires", business_type: "water_delivery",
      water_price_20l: 1000, water_price_12l: 600, driver_independent_collections_enabled: true)
    @driver = @company.users.create!(name: "Chofer", role: "driver", email_address: "race-#{SecureRandom.hex(6)}@test.com", password: "password123")
    @admin = @company.users.create!(name: "Admin", role: "admin", email_address: "race-admin-#{SecureRandom.hex(6)}@test.com", password: "password123")
    @customer = @company.customers.create!(name: "Cliente", street: "Mitre", locality: locality, water_account_opening_known: true)
    @route = @company.delivery_routes.create!(driver: @driver, scheduled_date: Date.current, status: "published")
    Water::AdjustAccount.new(customer: @customer, actor: @admin, amount: 5000, direction: "debit",
      reason: "Apertura de ensayo", office_request_id: SecureRandom.uuid).call
    @operation = process("6000")
    @blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new("%PDF-1.4\nprueba"), filename: "prueba.pdf", content_type: "application/pdf", service_name: "test")
    @uuid = SecureRandom.uuid
  end

  teardown do
    # Esta clase usa conexiones reales y exclusivamente la base aislada exigida por test_helper.
    connection = ActiveRecord::Base.connection
    connection.transaction do
      connection.disable_referential_integrity do
        connection.tables.each do |table|
          next if %w[ar_internal_metadata schema_migrations].include?(table)
          connection.execute("DELETE FROM #{connection.quote_table_name(table)}")
        end
      end
    end
  end

  test "recepción y resolución concurrentes convergen en ambos órdenes y sus reintentos" do
    [ :receipt, :resolution ].each do |first|
      operation = first == :receipt ? @operation : process("6000")
      uuid = SecureRandom.uuid
      blob = first == :receipt ? @blob : ActiveStorage::Blob.create_and_upload!(io: StringIO.new("otro"), filename: "otro.pdf", content_type: "application/pdf", service_name: "test")
      entered, release, second_started = Queue.new, Queue.new, Queue.new
      actions = {
        receipt: -> { DriverSync::ReceiptResolution.receive!(operation: SyncOperation.find(operation.id), blob: ActiveStorage::Blob.find(blob.id), evidence_uuid: uuid) },
        resolution: -> { resolve(operation.id) }
      }
      holder = Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          SyncOperation.find(operation.id).with_lock do
            entered << true
            release.pop
            actions.fetch(first).call
          end
        end
      end
      Timeout.timeout(10) { entered.pop }
      waiter = Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          second_started << true
          actions.fetch(first == :receipt ? :resolution : :receipt).call
        end
      end
      Timeout.timeout(10) { second_started.pop }
      release << true
      Timeout.timeout(20) { holder.value; waiter.value }
      2.times { actions[:receipt].call }
      payment = DriverSync::ReceiptResolution.payment_for(operation.reload)
      assert_equal blob.id, payment.receipt.blob_id
      assert_equal 1, operation.sync_operation_evidences.count
      assert_equal payment.id, operation.sync_operation_evidences.sole.resolved_payment_id
      assert_equal "rejected", operation.status
    ensure
      release << true if holder&.alive?
      holder&.join(5)
      waiter&.join(5)
    end
    assert_equal 2, @company.water_payments.count
    assert_equal 1, @customer.water_account_entries.count
  end

  test "dos cargas simultáneas del mismo archivo no duplican la evidencia" do
    ready = Queue.new
    threads = 2.times.map do
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          ready.pop
          DriverSync::ReceiptResolution.receive!(operation: SyncOperation.find(@operation.id),
            blob: ActiveStorage::Blob.find(@blob.id), evidence_uuid: @uuid)
        end
      end
    end
    2.times { ready << true }
    Timeout.timeout(20) { threads.each(&:value) }
    assert_equal 1, @operation.sync_operation_evidences.count
    resolve(@operation.id)
    assert_equal @blob.id, DriverSync::ReceiptResolution.payment_for(@operation.reload).receipt.blob_id
  end

  test "un cambio de ruta conserva el archivo para vinculación explícita" do
    second_route = @company.delivery_routes.create!(driver: @driver, scheduled_date: Date.current, status: "published")
    resolve(@operation.id, second_route.id)
    evidence = DriverSync::ReceiptResolution.receive!(operation: @operation.reload, blob: @blob, evidence_uuid: @uuid)
    payment = DriverSync::ReceiptResolution.target_payment(@operation)
    assert_nil evidence.resolved_at
    assert_not payment.receipt.attached?
    @operation.with_lock do
      DriverSync::ReceiptResolution.attach!(operation: @operation, evidence: evidence, payment: payment,
        actor: @admin, reason: "Se verificó el cambio de ruta")
    end
    assert_equal @blob.id, payment.reload.receipt.blob_id
    assert_equal @admin.id, evidence.reload.resolved_by_id
  end

  test "la resolución no agrega archivos a transferencias ya confirmadas" do
    resolve(@operation.id)
    payment = DriverSync::ReceiptResolution.payment_for(@operation.reload)
    Water::ReviewTransfer.new(payment: payment, reviewer: @admin, decision: "confirmed").call
    evidence = DriverSync::ReceiptResolution.receive!(operation: @operation, blob: @blob, evidence_uuid: @uuid)
    assert_nil evidence.resolved_at
    assert_not payment.reload.receipt.attached?
    assert_equal "confirmed", payment.status
    assert_equal 2, @customer.water_account_entries.count
    original = payment.attributes
    @operation.with_lock do
      DriverSync::ReceiptResolution.attach!(operation: @operation, evidence: evidence, payment: payment,
        actor: @admin, reason: "Comprobante verificado luego de confirmar")
    end
    assert_equal payment.id, evidence.reload.resolved_payment_id
    assert_equal original, payment.reload.attributes
    assert_not payment.receipt.attached?
    assert_equal 2, @customer.water_account_entries.count
  end

  private

  def process(amount, route_id = @route.id)
    DriverSync::ProcessOperation.new(user: @driver, params: { action: "collect_payment", operation_id: SecureRandom.uuid,
      payload: { customer_id: @customer.id, delivery_route_id: route_id, scheduled_date: Date.current.iso8601,
        payments: { cash: "0", transfer: amount } } }).call.operation
  end

  def resolve(id, route_id = @route.id)
    original = SyncOperation.find(id)
    original.with_lock do
      next original.confirmed_operation if original.resolved_at?
      applied = process("500", route_id)
      raise applied.error_message unless applied.status == "applied"
      original.update!(confirmed_operation: applied, resolved_by: @admin, resolved_at: Time.current,
        resolution_decision: "retry", resolution_reason: "Importe revisado")
      DriverSync::ReceiptResolution.attach_staged!(original)
    end
  end
end
