require "test_helper"

class DriverCollectionsTest < ActionDispatch::IntegrationTest
  setup do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Cobros móviles")
    @company = Company.create!(name: "Agua cobros", province_name: "Buenos Aires", business_type: "water_delivery",
      water_price_20l: 1000, water_price_12l: 600, driver_independent_collections_enabled: true)
    @driver = @company.users.create!(name: "Cobrador", email_address: "driver-collections@test.com", password: "password123", role: "driver")
    @customer = @company.customers.create!(name: "Cliente con deuda", street: "San Martín", locality: locality,
      water_account_opening_known: true)
    @route = @company.delivery_routes.create!(driver: @driver, scheduled_date: Date.current, status: "published")
    admin = @company.users.create!(name: "Admin", email_address: "admin-collections@test.com", password: "password123", role: "admin")
    Water::AdjustAccount.new(customer: @customer, actor: admin, amount: 5000, direction: "debit",
      reason: "Deuda inicial", office_request_id: SecureRandom.uuid).call
  end

  test "cobra sin visita ni venta y suma efectivo a la rendición" do
    result = collect(cash: "2000")
    assert_equal "applied", result.operation.status, result.operation.error_message
    assert_equal "in_progress", @route.reload.status
    payment = @customer.water_payments.sole
    assert_nil payment.stop_id
    assert_equal @route.id, payment.delivery_route_id
    assert_equal "confirmed", payment.status
    assert_equal @driver.id, payment.actor_id
    assert_equal 3000, @customer.water_account_balance
    assert_equal 0, @company.stops.count
    assert_equal 2000, DeliveryRoute.build_day_totals([ @route.reload ])[:water_cash]
    assert_equal 2000, RouteReconciliation.snapshot_for([], route: @route)["independent_payments"].first[1].to_d
  end

  test "acepta pagos parciales mixtos y cancelación total sin duplicar UUID" do
    first_id = SecureRandom.uuid
    first = collect(cash: "1000", transfer: "500", id: first_id)
    assert_equal "applied", first.operation.status, first.operation.error_message
    assert collect(cash: "1000", transfer: "500", id: first_id).idempotent_replay
    assert_equal 2, @customer.water_payments.count
    assert_equal 4000, @customer.water_account_balance
    assert_equal 500, @customer.water_pending_transfers
    second = collect(cash: "3500")
    assert_equal "applied", second.operation.status, second.operation.error_message
    assert_equal 500, @customer.water_account_balance
    assert_equal 0, @customer.water_projected_balance
    assert_equal 4500, DeliveryRoute.build_day_totals([ @route.reload ])[:water_cash]
    assert_equal 500, DeliveryRoute.build_day_totals([ @route.reload ])[:water_transfer_pending]
  end

  test "rechaza exceso cuando administración modifica el saldo antes de sincronizar" do
    admin = @company.admins.first
    Water::AdjustAccount.new(customer: @customer, actor: admin, amount: 3000, direction: "credit",
      reason: "Ajuste concurrente", office_request_id: SecureRandom.uuid).call
    result = collect(cash: "4000")
    assert_equal "rejected", result.operation.status
    assert_match(/saldo cambió/, result.operation.error_message)
    assert_equal 0, @customer.water_payments.count
    assert_equal 0, @company.stops.count
  end

  test "dos repartidores no pueden cobrar más que la deuda compartida" do
    assert_equal "applied", collect(cash: "3500").operation.status
    other = @company.users.create!(name: "Segundo", email_address: "second-collections@test.com",
      password: "password123", role: "driver")
    other_route = @company.delivery_routes.create!(driver: other, scheduled_date: Date.current, status: "published")
    result = DriverSync::ProcessOperation.new(user: other, params: {
      operation_id: SecureRandom.uuid, action: "collect_payment", payload: {
        customer_id: @customer.id, delivery_route_id: other_route.id, scheduled_date: Date.current.iso8601,
        payments: { cash: "2000", transfer: "0" } }
    }).call
    assert_equal "rejected", result.operation.status
    assert_equal 1500, @customer.water_account_balance
    assert_equal 1, @customer.water_payments.count
  end

  test "no cobra si falta permiso, hay saldo desconocido o ruta ajena" do
    @company.update!(driver_independent_collections_enabled: false)
    assert_equal "rejected", collect(cash: "100").operation.status
    @company.reload.update!(driver_independent_collections_enabled: true)
    @customer.update!(water_account_opening_known: false)
    assert_match(/saldo/, collect(cash: "100").operation.error_message)
    @customer.update!(water_account_opening_known: true)
    other = @company.users.create!(name: "Otro", email_address: "other-collections@test.com", password: "password123", role: "driver")
    route = @company.delivery_routes.create!(driver: other, scheduled_date: Date.current, status: "published")
    assert_equal "rejected", collect(cash: "100", route_id: route.id).operation.status
    assert_equal 0, @customer.water_payments.count
  end

  test "aísla clientes de otras empresas y exige UUID" do
    other = Company.create!(name: "Otra agua", province_name: "Buenos Aires", business_type: "water_delivery",
      water_price_20l: 1000, water_price_12l: 600)
    foreign = other.customers.create!(name: "Ajeno", street: "Paz", locality: @customer.locality)
    assert_equal "rejected", collect(cash: "100", customer_id: foreign.id).operation.status
    assert_raises(ArgumentError) { collect(cash: "100", id: "sin-uuid") }
    assert_equal 0, @company.water_payments.count
  end

  test "catálogo autorizado informa deuda y la ruta rendida bloquea nuevos cobros" do
    post session_path, params: { email_address: @driver.email_address, password: "password123" }
    get driver_opportunities_path, as: :json
    assert_response :success
    assert response.parsed_body.fetch("permissions").fetch("collections")
    assert_equal "5000.0", response.parsed_body.fetch("customers").first.fetch("account_balance")
    @route.create_route_reconciliation!(company: @company, confirmed_by: @company.admins.first,
      expected_cash: 0, counted_cash: 0, difference: 0, collected_total: 0,
      collections_snapshot: RouteReconciliation.snapshot_for([], route: @route), confirmed_at: Time.current)
    assert_match(/rendida/, collect(cash: "100").operation.error_message)
  end

  test "comprobante de transferencia se adjunta una vez al pago autorizado" do
    result = collect(cash: "0", transfer: "250")
    payment = @customer.water_payments.sole
    blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new("%PDF-1.4\nprueba"),
      filename: "comprobante.pdf", content_type: "application/pdf", service_name: "test",
      metadata: { rutahoy_company_id: @company.id, rutahoy_uploaded_by_id: @driver.id })
    foreign_blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new("%PDF-1.4\najeno"),
      filename: "ajeno.pdf", content_type: "application/pdf", service_name: "test",
      metadata: { rutahoy_company_id: @company.id + 1, rutahoy_uploaded_by_id: @driver.id })
    post session_path, params: { email_address: @driver.email_address, password: "password123" }
    post driver_payment_receipt_path(result.operation.operation_id), params: { signed_blob_id: foreign_blob.signed_id }, as: :json
    assert_response :unprocessable_entity
    assert_not payment.reload.receipt.attached?
    2.times do
      post driver_payment_receipt_path(result.operation.operation_id), params: { signed_blob_id: blob.signed_id }, as: :json
      assert_response :success
      assert_equal payment.id, response.parsed_body.fetch("id")
    end
    assert_equal blob.id, payment.reload.receipt.blob_id
    assert_equal 1, ActiveStorage::Attachment.where(record: payment, name: "receipt").count
  end

  test "comprobante recibido antes de corregir el cobro queda en el pago válido" do
    rejected = collect(cash: "0", transfer: "6000").operation
    assert_equal "rejected", rejected.status
    blob = receipt_blob("antes.pdf")
    post session_path, params: { email_address: @driver.email_address, password: "password123" }
    post driver_payment_receipt_path(rejected.operation_id), params: {
      signed_blob_id: blob.signed_id, evidence_uuid: SecureRandom.uuid }, as: :json
    assert_response :success
    assert_equal blob.id, rejected.sync_operation_evidences.sole.file.blob_id
    delete session_path
    admin = @company.admins.first
    post session_path, params: { email_address: admin.email_address, password: "password123" }
    patch resolve_admin_sync_operation_path(rejected), params: {
      resolution_decision: "retry", corrections: { payments: { transfer: "500" } },
      resolution_reason: "Importe verificado" }
    assert_response :redirect
    payment = @company.water_payments.find_by!(sync_operation: rejected.reload.confirmed_operation, method: "transfer")
    assert_equal blob.id, payment.receipt.blob_id
    assert_equal blob.id, rejected.sync_operation_evidences.sole.file.blob_id
  end

  test "comprobante recibido después de corregir usa el UUID original con trazabilidad" do
    rejected = collect(cash: "0", transfer: "6000").operation
    admin = @company.admins.first
    post session_path, params: { email_address: admin.email_address, password: "password123" }
    patch resolve_admin_sync_operation_path(rejected), params: {
      resolution_decision: "retry", corrections: { payments: { transfer: "500" } },
      resolution_reason: "Importe verificado" }
    assert_equal "retry", rejected.reload.resolution_decision
    blob = receipt_blob("despues.pdf")
    delete session_path
    post session_path, params: { email_address: @driver.email_address, password: "password123" }
    post driver_payment_receipt_path(rejected.operation_id), params: { signed_blob_id: blob.signed_id }, as: :json
    assert_response :success
    payment = @company.water_payments.find_by!(sync_operation: rejected.confirmed_operation, method: "transfer")
    assert_equal blob.id, payment.receipt.blob_id
    assert_equal 1, @company.water_payments.count
  end

  test "un cambio de ruta requiere vinculación explícita y sus reintentos son idempotentes" do
    rejected = collect(cash: "0", transfer: "6000").operation
    other_route = @company.delivery_routes.create!(driver: @driver, scheduled_date: Date.current, status: "published")
    corrected = collect(cash: "0", transfer: "500", route_id: other_route.id).operation
    rejected.update!(confirmed_operation: corrected, resolved_at: Time.current, resolved_by: @company.admins.first,
      resolution_decision: "retry", resolution_reason: "Se verificó otra ruta")
    blob = receipt_blob("otra-ruta.pdf")
    uuid = SecureRandom.uuid
    post session_path, params: { email_address: @driver.email_address, password: "password123" }
    2.times do
      post driver_payment_receipt_path(rejected.operation_id), params: { signed_blob_id: blob.signed_id, evidence_uuid: uuid }, as: :json
      assert_response :success
    end
    evidence = rejected.sync_operation_evidences.sole
    payment = @company.water_payments.sole
    assert_not payment.receipt.attached?
    delete session_path
    post session_path, params: { email_address: @company.admins.first.email_address, password: "password123" }
    get admin_sync_operations_path
    assert_select "a[href=?]", admin_sync_operation_path(rejected)
    get admin_sync_operation_path(rejected)
    assert_includes response.body, "Comprobante pendiente de vinculación"
    patch resolve_receipt_admin_sync_operation_path(rejected), params: { evidence_id: evidence.id }
    assert_nil evidence.reload.resolved_at
    2.times do
      patch resolve_receipt_admin_sync_operation_path(rejected), params: {
        evidence_id: evidence.id, resolution_reason: "Archivo cotejado con el cambio de ruta" }
      assert_response :redirect
    end
    assert_equal payment.id, evidence.reload.resolved_payment_id
    assert_equal blob.id, payment.reload.receipt.blob_id
    assert_equal 1, @company.water_payments.count
    assert_equal 1, @customer.water_account_entries.count
    get admin_sync_operations_path
    assert_select "a[href=?]", admin_sync_operation_path(rejected), count: 0
  end

  test "administración archiva un comprobante con motivo sin borrar el archivo ni crear pagos" do
    rejected = collect(cash: "0", transfer: "6000").operation
    blob = receipt_blob("archivado.pdf")
    uuid = SecureRandom.uuid
    DriverSync::ReceiptResolution.receive!(operation: rejected, blob: blob, evidence_uuid: uuid)
    evidence = rejected.sync_operation_evidences.sole
    post session_path, params: { email_address: @company.admins.first.email_address, password: "password123" }
    patch resolve_receipt_admin_sync_operation_path(rejected), params: { evidence_id: evidence.id, receipt_decision: "archive" }
    assert_nil evidence.reload.resolved_at
    2.times do
      patch resolve_receipt_admin_sync_operation_path(rejected), params: {
        evidence_id: evidence.id, receipt_decision: "archive", resolution_reason: "Archivo duplicado verificado con el chofer" }
      assert_response :redirect
    end
    assert evidence.reload.resolved_at
    assert_nil evidence.resolved_payment_id
    assert_equal blob.id, evidence.file.blob_id
    assert_equal "%PDF-1.4\nprueba", evidence.file.download
    DriverSync::ReceiptResolution.receive!(operation: rejected, blob: blob, evidence_uuid: uuid)
    assert_equal 1, rejected.sync_operation_evidences.count
    assert_equal 0, @company.water_payments.count
  end

  test "un cobro confirmado no admite adjuntar un comprobante nuevo" do
    result = collect(cash: "0", transfer: "250")
    payment = @customer.water_payments.sole
    Water::ReviewTransfer.new(payment: payment, reviewer: @company.admins.first, decision: "confirmed", reason: "").call
    blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new("%PDF-1.4\nprueba"),
      filename: "comprobante.pdf", content_type: "application/pdf", service_name: "test",
      metadata: { rutahoy_company_id: @company.id, rutahoy_uploaded_by_id: @driver.id })

    post session_path, params: { email_address: @driver.email_address, password: "password123" }
    post driver_payment_receipt_path(result.operation.operation_id), params: { signed_blob_id: blob.signed_id }, as: :json
    assert_response :conflict
    assert_not payment.reload.receipt.attached?
  end

  test "administración consulta origen y confirma la rendición sin visitas" do
    collect(cash: "700")
    @route.update!(status: "completed")
    admin = @company.admins.first
    post session_path, params: { email_address: admin.email_address, password: "password123" }
    get reconciliation_admin_delivery_route_path(@route)
    assert_response :success
    assert_includes response.body, "Cobranzas independientes"
    assert_includes response.body, @customer.name
    assert_includes response.body, @driver.name
    post confirm_reconciliation_admin_delivery_route_path(@route), params: { counted_cash: "700" }
    assert_redirected_to reconciliation_admin_delivery_route_path(@route)
    assert_equal 700, @route.reload.route_reconciliation.expected_cash
    assert_equal 0, @route.route_reconciliation.difference
    get admin_export_water_visits_path(from: Date.current, to: Date.current, delivery_route_id: @route.id, format: :csv)
    assert_response :success
    assert_includes response.body, "Cobro independiente"
  end

  test "transferencia conserva origen y se confirma aunque la ruta se reasigne después" do
    result = collect(cash: "0", transfer: "500")
    payment = @customer.water_payments.sole
    other = @company.users.create!(name: "Relevo", email_address: "replacement-collections@test.com",
      password: "password123", role: "driver")
    @route.update!(driver: other)
    Water::ReviewTransfer.new(payment: payment, reviewer: @company.admins.first, decision: "confirmed", reason: "").call
    assert_equal "confirmed", payment.reload.status
    assert_equal @driver.id, payment.actor_id
    assert_equal @route.id, payment.delivery_route_id
    assert_equal result.operation.id, payment.sync_operation_id
    assert_equal 4500, @customer.water_account_balance
  end

  private

  def receipt_blob(filename)
    ActiveStorage::Blob.create_and_upload!(io: StringIO.new("%PDF-1.4\nprueba"),
      filename: filename, content_type: "application/pdf", service_name: "test",
      metadata: { rutahoy_company_id: @company.id, rutahoy_uploaded_by_id: @driver.id })
  end

  def collect(cash:, transfer: "0", id: SecureRandom.uuid, route_id: @route.id, customer_id: @customer.id)
    DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: id, action: "collect_payment",
      payload: { customer_id: customer_id, delivery_route_id: route_id, scheduled_date: Date.current.iso8601,
        payments: { cash: cash, transfer: transfer }, reference: "Cobro en calle" }
    }).call
  end
end
