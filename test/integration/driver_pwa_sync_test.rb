require "test_helper"

class DriverPwaSyncTest < ActionDispatch::IntegrationTest
  setup do
    @loc = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Quilmes", latitude: -34.7206, longitude: -58.2546)
    @company = Company.create!(name: "Repartos Sur", province_name: "Buenos Aires")
    @admin = @company.users.create!(name: "Mara Admin", email_address: "mara-sync@test.com", password: "password123", role: "admin")
    @driver = @company.users.create!(name: "Diego", email_address: "diego-sync@test.com", password: "password123", role: "driver")
    @other_driver = @company.users.create!(name: "Leo", email_address: "leo-sync@test.com", password: "password123", role: "driver")
    @customer = @company.customers.create!(name: "Kiosco", street: "Rivadavia", street_number: "100", locality: @loc)
    @route = @company.delivery_routes.create!(scheduled_date: Date.new(2026, 12, 16), driver: @driver, status: "published")
    @stop = @company.stops.create!(
      scheduled_date: Date.new(2026, 12, 16),
      delivery_route: @route,
      customer: @customer,
      amount_to_collect: 15000
    )

    post session_path, params: { email_address: @driver.email_address, password: "password123" }
    assert_response :redirect
  end

  test "sync_operations applies start_route, close_stop, finish_route and handles 422 rejections" do
    post driver_sync_operations_path, params: {
      operation_id: SecureRandom.uuid,
      action_type: "start_route",
      client_recorded_at: Time.current.iso8601,
      payload: { delivery_route_id: @route.id }
    }, as: :json
    assert_response :ok
    assert_equal @route.scheduled_date.iso8601, response.parsed_body["scheduled_date"]
    assert_equal "in_progress", @route.reload.status

    op_id = SecureRandom.uuid
    post driver_sync_operations_path, params: {
      operation_id: op_id,
      action_type: "close_stop",
      client_recorded_at: Time.current.iso8601,
      payload: { stop_id: @stop.id, status: "delivered", collected_amount: 15000, payment_method: "cash" }
    }, as: :json
    assert_response :ok
    assert_equal "delivered", @stop.reload.status
    assert_equal "completed", @route.reload.status
    get driver_today_path(date: @route.scheduled_date), as: :json
    assert_equal BigDecimal("15000"), response.parsed_body.dig("routes", 0, "cash_to_render").to_d

    # Replay idempotente
    post driver_sync_operations_path, params: {
      operation_id: op_id,
      action_type: "close_stop",
      payload: { stop_id: @stop.id, status: "delivered" }
    }, as: :json
    assert_response :ok
    assert_equal true, response.parsed_body["idempotent_replay"]
    assert_equal @route.scheduled_date.iso8601, response.parsed_body["scheduled_date"]

    # Rechazo 422 por fecha de reprogramación inválida
    post driver_sync_operations_path, params: {
      operation_id: SecureRandom.uuid,
      action_type: "close_stop",
      payload: { stop_id: @stop.id, status: "rescheduled", rescheduled_to_date: "2026-12-16" }
    }, as: :json
    assert_response :unprocessable_entity
    assert_equal "conflict", response.parsed_body["status"]
    assert response.parsed_body["error_message"].present?
  end

  test "administración reintenta un cierre rechazado cuando no existe otro cierre" do
    rejected = DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: SecureRandom.uuid, action: "close_stop",
      payload: { stop_id: @stop.id, status: "invalid", collected_amount: "0" }
    }).call.operation
    assert_equal "rejected", rejected.status
    delete session_path
    post session_path, params: { email_address: @admin.email_address, password: "password123" }
    get admin_sync_operation_path(rejected)
    assert_response :success
    assert_select "button", text: "Corregir y reintentar"
    patch resolve_admin_sync_operation_path(rejected), params: {
      resolution_decision: "retry", corrections: { status: "delivered", collected_amount: "0" },
      resolution_reason: "Resultado confirmado con el repartidor" }
    assert_equal "retry", rejected.reload.resolution_decision
    assert_equal "applied", rejected.confirmed_operation.status
    assert_equal "delivered", @stop.reload.status
  end

  test "sync de entrega parcial es idempotente y conserva cobro e incidencia" do
    operation_id = SecureRandom.uuid
    payload = { stop_id: @stop.id, status: "partially_delivered",
      pending_merchandise_summary: "Una caja pendiente", collected_amount: 5000,
      payment_method: "transfer", driver_notes: "Faltó un bulto" }

    2.times do |attempt|
      post driver_sync_operations_path, params: {
        operation_id: operation_id, action_type: "close_stop", payload: payload
      }, as: :json
      assert_response :ok
      assert_equal(attempt == 1, response.parsed_body["idempotent_replay"])
    end

    assert_equal "partially_delivered", @stop.reload.status
    assert_equal BigDecimal("5000"), @stop.collected_amount
    assert_equal "transfer", @stop.payment_method
    assert_equal 1, @company.incidents.where(stop: @stop, outcome: "partial").count
    get driver_today_path(date: @route.scheduled_date), as: :json
    assert_equal [ @company.incidents.find_by!(stop: @stop).id ], response.parsed_body["incidents"].map { |incident| incident["id"] }
    assert_equal 1, @company.sync_operations.where(operation_id: operation_id).count
    assert_equal 1, @company.stops.count

    photo = build_direct_upload_blob("faltante.png", "image/png", "\x89PNG\r\n\x1a\nfoto")
    post driver_stop_evidences_path(@stop), params: {
      evidence_uuid: SecureRandom.uuid, operation_id: operation_id,
      kind: "attachment", signed_blob_id: photo.signed_id
    }, as: :json
    assert_response :created
    assert_equal 1, @stop.stop_evidences.count

    delete session_path
    post session_path, params: { email_address: @admin.email_address, password: "password123" }
    get admin_incident_path(@company.incidents.find_by!(operation_id: operation_id))
    assert_response :success
    assert_select "a", text: "faltante.png"
  end

  test "changing driver account returns only the new identity and never replays another driver operation" do
    get driver_today_path(date: @route.scheduled_date), as: :json
    assert_equal @driver.id, response.parsed_body["user_id"]
    assert_includes response.headers["Cache-Control"], "no-store"
    assert_equal @company.id, response.parsed_body["company_id"]
    assert_equal [ @route.id ], response.parsed_body["routes"].map { |route| route["id"] }

    op_id = SecureRandom.uuid
    post driver_sync_operations_path, params: { operation_id: op_id, action_type: "start_route", payload: { delivery_route_id: @route.id } }, as: :json
    assert_response :ok
    delete session_path
    post session_path, params: { email_address: @other_driver.email_address, password: "password123" }
    get driver_today_path(date: @route.scheduled_date), as: :json
    assert_equal @other_driver.id, response.parsed_body["user_id"]
    assert_empty response.parsed_body["routes"]
    post driver_sync_operations_path, params: { operation_id: op_id, action_type: "start_route", payload: { delivery_route_id: @route.id } }, as: :json
    assert_response :bad_request

    assert_no_difference "SyncOperation.count" do
      post driver_sync_operations_path, params: {
        client_company_id: @company.id, client_user_id: @driver.id,
        operation_id: SecureRandom.uuid, action_type: "close_stop",
        payload: { stop_id: @stop.id, status: "delivered" }
      }, as: :json
    end
    assert_response :conflict
    assert_equal "session_changed", response.parsed_body["code"]
    assert_equal "pending", @stop.reload.status

    post driver_stop_evidences_path(@stop), params: {
      client_company_id: @company.id, client_user_id: @driver.id,
      evidence_uuid: SecureRandom.uuid, operation_id: op_id, kind: "photo", signed_blob_id: "invalid"
    }, as: :json
    assert_response :conflict
    assert_equal "session_changed", response.parsed_body["code"]
  end

  test "service worker does not cache authenticated driver responses" do
    get pwa_service_worker_path
    assert_response :success
    assert_includes response.body, 'url.pathname === "/repartidor/hoy"'
    assert_includes response.body, 'fetch(request, { cache: "no-store" }).catch'
    assert_not_includes response.body, 'cache.put(req, copy)\n        }\n        return res'
  end

  test "offline shell is generic and contains no session credentials" do
    previous_forgery_protection = ActionController::Base.allow_forgery_protection
    ActionController::Base.allow_forgery_protection = true
    get pwa_offline_shell_path
    assert_response :success
    assert_not_includes response.body, @driver.name
    assert_not_includes response.body, @company.name
    assert_not_includes response.body, 'name="csrf-token"'
    assert_not_includes response.body, 'name="authenticity_token"'
    assert_select '[data-controller="driver-pwa"]'
  ensure
    ActionController::Base.allow_forgery_protection = previous_forgery_protection
  end

  test "stop_evidences requires a confirmed close and never replaces signature" do
    photo = build_direct_upload_blob("foto.png", "image/png", "\x89PNG\r\n\x1a\nfake-png")
    ev_uuid = SecureRandom.uuid
    close_id = SecureRandom.uuid

    post driver_stop_evidences_path(@stop), params: {
      evidence_uuid: SecureRandom.uuid, operation_id: close_id, kind: "photo", signed_blob_id: photo.signed_id
    }, as: :json
    assert_response :unprocessable_entity

    post driver_sync_operations_path, params: {
      operation_id: close_id, action_type: "close_stop", payload: { stop_id: @stop.id, status: "delivered" }
    }, as: :json
    assert_response :ok

    post driver_stop_evidences_path(@stop), params: {
      evidence_uuid: ev_uuid,
      operation_id: close_id,
      kind: "photo",
      signed_blob_id: photo.signed_id
    }, as: :json
    assert_response :created
    assert_equal false, response.parsed_body["idempotent_replay"]
    assert StopEvidence.find_by!(evidence_uuid: ev_uuid).file.attached?

    # Replay idempotente
    post driver_stop_evidences_path(@stop), params: {
      evidence_uuid: ev_uuid,
      operation_id: close_id,
      kind: "photo",
      signed_blob_id: photo.signed_id
    }, as: :json
    assert_response :ok
    assert_equal true, response.parsed_body["idempotent_replay"]

    pdf = build_direct_upload_blob("remito.pdf", "application/pdf", "%PDF-1.7 prueba")
    pdf_uuid = SecureRandom.uuid
    post driver_stop_evidences_path(@stop), params: {
      evidence_uuid: pdf_uuid,
      operation_id: close_id,
      kind: "attachment",
      signed_blob_id: pdf.signed_id
    }, as: :json
    assert_response :created
    assert_equal "application/pdf", StopEvidence.find_by!(evidence_uuid: pdf_uuid).file.blob.content_type

    other_company = Company.create!(name: "Otra empresa", province_name: "Buenos Aires")
    foreign_blob = build_direct_upload_blob(
      "ajeno.pdf",
      "application/pdf",
      "%PDF privado",
      metadata: { rutahoy_company_id: other_company.id, rutahoy_uploaded_by_id: @driver.id }
    )
    post driver_stop_evidences_path(@stop), params: {
      evidence_uuid: SecureRandom.uuid,
      operation_id: close_id,
      kind: "attachment",
      signed_blob_id: foreign_blob.signed_id
    }, as: :json
    assert_response :unprocessable_entity

    # Tipo de archivo inválido -> 422 sin dejar registro huérfano
    bad_uuid = SecureRandom.uuid
    invalid_blob = build_direct_upload_blob("nota.txt", "text/plain", "hola")
    post driver_stop_evidences_path(@stop), params: {
      evidence_uuid: bad_uuid,
      operation_id: close_id,
      kind: "attachment",
      signed_blob_id: invalid_blob.signed_id
    }, as: :json
    assert_response :unprocessable_entity
    assert_nil StopEvidence.find_by(evidence_uuid: bad_uuid)

    # Firma: segunda firma en la misma parada reemplaza la existente
    sig1_uuid = SecureRandom.uuid
    sig2_uuid = SecureRandom.uuid
    sig1 = build_direct_upload_blob("firma1.png", "image/png", "\x89PNG\r\n\x1a\nsig1")
    post driver_stop_evidences_path(@stop), params: {
      evidence_uuid: sig1_uuid,
      operation_id: close_id,
      kind: "signature",
      signed_blob_id: sig1.signed_id
    }, as: :json
    assert_response :created

    sig2 = build_direct_upload_blob("firma2.png", "image/png", "\x89PNG\r\n\x1a\nsig2")
    post driver_stop_evidences_path(@stop), params: {
      evidence_uuid: sig2_uuid,
      operation_id: close_id,
      kind: "signature",
      signed_blob_id: sig2.signed_id
    }, as: :json
    assert_response :conflict
    assert_equal 1, @stop.stop_evidences.where(kind: "signature").count
    assert_equal sig1_uuid, @stop.stop_evidences.find_by!(kind: "signature").evidence_uuid

    # Parada de otro repartidor -> 404
    other_route = @company.delivery_routes.create!(scheduled_date: Date.new(2026, 12, 16), driver: @other_driver, status: "published")
    other_stop = @company.stops.create!(scheduled_date: Date.new(2026, 12, 16), delivery_route: other_route, customer: @customer)
    other_file = build_direct_upload_blob("foto.png", "image/png", "\x89PNG\r\n\x1a\nfake")
    post driver_stop_evidences_path(other_stop), params: {
      evidence_uuid: SecureRandom.uuid,
      operation_id: SecureRandom.uuid,
      kind: "attachment",
      signed_blob_id: other_file.signed_id
    }, as: :json
    assert_response :not_found
  end

  test "direct upload metadata endpoint only accepts authenticated drivers and allowed file metadata" do
    attributes = {
      filename: "prueba.pdf",
      byte_size: 12,
      checksum: Digest::MD5.base64digest("%PDF prueba"),
      content_type: "application/pdf"
    }

    post driver_direct_uploads_path, params: { blob: attributes }, as: :json
    assert_response :success
    assert response.parsed_body.dig("direct_upload", "url").present?
    assert response.parsed_body["signed_id"].present?

    delete session_path
    post driver_direct_uploads_path, params: { blob: attributes }, as: :json
    assert_response :unauthorized
  end

  test "admin history shows attached files by their original filename" do
    blob = build_direct_upload_blob("remito.pdf", "application/pdf", "%PDF remito")
    evidence = @company.stop_evidences.new(
      stop: @stop,
      uploaded_by: @driver,
      operation_id: SecureRandom.uuid,
      evidence_uuid: SecureRandom.uuid,
      kind: "attachment"
    )
    evidence.file.attach(blob)
    evidence.save!
    @route.update!(status: "completed")

    delete session_path
    post session_path, params: { email_address: @admin.email_address, password: "password123" }
    assert_response :redirect

    get admin_reports_path(route_id: @route.id)
    assert_response :success
    assert_select "a[href*='/rails/active_storage/blobs/redirect/']", text: "remito.pdf"
  end

  test "admin concilia un cierre duplicado sin aplicar el cobro y conserva la evidencia" do
    first = SecureRandom.uuid
    duplicate = SecureRandom.uuid
    payload = { stop_id: @stop.id, status: "delivered", collected_amount: 5000, payment_method: "cash" }
    post driver_sync_operations_path, params: { operation_id: first, action_type: "close_stop", payload: payload }, as: :json
    assert_response :ok
    post driver_sync_operations_path, params: { operation_id: duplicate, action_type: "close_stop", payload: payload }, as: :json
    assert_response :unprocessable_entity
    rejected = @company.sync_operations.find_by!(operation_id: duplicate)
    blob = build_direct_upload_blob("duplicado.pdf", "application/pdf", "%PDF duplicado")
    evidence_id = SecureRandom.uuid
    2.times do
      post driver_stop_evidences_path(@stop), params: { evidence_uuid: evidence_id, operation_id: duplicate, kind: "attachment", signed_blob_id: blob.signed_id }, as: :json
      assert_response :success
    end
    assert_equal 1, rejected.sync_operation_evidences.count
    get resolutions_driver_sync_operations_path, params: { operation_ids: [ duplicate ] }, as: :json
    assert_empty response.parsed_body["resolved"]

    delete session_path
    post session_path, params: { email_address: @admin.email_address, password: "password123" }
    get admin_sync_operation_path(rejected)
    assert_response :success
    assert_includes response.body, first
    assert_includes response.body, duplicate
    patch resolve_admin_sync_operation_path(rejected), params: { resolution_reason: "Mismo cierre y cobro" }
    assert_response :redirect
    assert_equal @admin, rejected.reload.resolved_by
    assert_equal "duplicate", rejected.resolution_decision
    assert_equal first, rejected.confirmed_operation.operation_id
    assert_equal BigDecimal("5000"), @stop.reload.collected_amount
    assert_equal 1, @company.sync_operations.where(status: "applied", action: "close_stop").count

    delete session_path
    foreign_company = Company.create!(name: "Otra empresa", province_name: "Buenos Aires")
    foreign_admin = foreign_company.users.create!(name: "Otra admin", email_address: "other-admin-sync@test.com", password: "password123", role: "admin")
    post session_path, params: { email_address: foreign_admin.email_address, password: "password123" }
    get admin_sync_operation_path(rejected)
    assert_response :not_found
    patch resolve_admin_sync_operation_path(rejected), params: { resolution_reason: "Ajena" }
    assert_response :not_found
    delete session_path
    post session_path, params: { email_address: @other_driver.email_address, password: "password123" }
    get resolutions_driver_sync_operations_path, params: { operation_ids: [ duplicate ] }, as: :json
    assert_empty response.parsed_body["resolved"]
    get resolutions_driver_sync_operations_path, as: :json
    assert_empty response.parsed_body.fetch("details")
    delete session_path
    post session_path, params: { email_address: @driver.email_address, password: "password123" }
    get resolutions_driver_sync_operations_path, params: { operation_ids: [ duplicate ] }, as: :json
    assert_equal [ duplicate ], response.parsed_body["resolved"]
    detail = response.parsed_body.fetch("details").sole
    assert_equal "Mismo cierre y cobro", detail.fetch("resolution_reason")
    assert_equal @route.scheduled_date.iso8601, detail.fetch("date")
    assert_equal @customer.display_name, detail.fetch("customer_name")
    assert detail.fetch("error_message").present?
    get resolutions_driver_sync_operations_path, as: :json
    assert_equal [ duplicate ], response.parsed_body.fetch("resolved")
  end

  test "conciliar un duplicado de agua no repite venta ni cobros" do
    company = Company.create!(name: "Agua conciliación", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 5000, water_price_12l: 3000)
    admin = company.users.create!(name: "Admin agua", email_address: "sync-water-admin@test.com", password: "password123", role: "admin")
    driver = company.users.create!(name: "Chofer agua", email_address: "sync-water-driver@test.com", password: "password123", role: "driver")
    customer = company.customers.create!(name: "Cliente agua", street: "Mitre", locality: @loc, water_account_opening_known: true)
    route = company.delivery_routes.create!(scheduled_date: Date.current, driver: driver, status: "published")
    stop = company.stops.create!(customer: customer, delivery_route: route, scheduled_date: Date.current, water_planned_20l: 1, water_unit_price_20l: 5000)
    payload = { stop_id: stop.id, payload_version: 2, water_visit_version: stop.water_visit_version,
      status: "delivered", water_delivered_20l: 1, payments: { cash: "3000", transfer: "2000" } }
    original = DriverSync::ProcessOperation.new(user: driver, params: { operation_id: SecureRandom.uuid, action: "close_stop", payload: payload }).call
    duplicate = DriverSync::ProcessOperation.new(user: driver, params: { operation_id: SecureRandom.uuid, action: "close_stop", payload: payload }).call
    assert_equal "applied", original.operation.status, original.operation.error_message
    assert_equal "conflict", duplicate.operation.status
    counts = [ company.water_account_entries.count, company.water_payments.count, company.water_container_movements.count ]
    assert_equal [ 2, 2, 1 ], counts
    assert_equal 2, company.water_payments.count
    delete session_path
    post session_path, params: { email_address: admin.email_address, password: "password123" }
    patch resolve_admin_sync_operation_path(duplicate.operation), params: { resolution_reason: "Misma visita" }
    assert_response :redirect
    assert duplicate.operation.reload.resolved_at?
    assert_equal counts, [ company.water_account_entries.count, company.water_payments.count, company.water_container_movements.count ]
  end

  test "un cierre tardío de una visita reasignada queda disponible para conciliar" do
    payload = { stop_id: @stop.id, status: "delivered", collected_amount: 5000, payment_method: "cash" }
    other_route = @company.delivery_routes.create!(scheduled_date: @stop.scheduled_date, driver: @other_driver, status: "published")
    @stop.update!(delivery_route: other_route)
    result = DriverSync::ProcessOperation.new(user: @other_driver, params: { operation_id: SecureRandom.uuid, action: "close_stop", payload: payload }).call
    assert_equal "applied", result.operation.status
    duplicate = SecureRandom.uuid
    post driver_sync_operations_path, params: { operation_id: duplicate, action_type: "close_stop", payload: payload }, as: :json
    assert_response :unprocessable_entity
    rejected = @company.sync_operations.find_by!(operation_id: duplicate)
    assert_equal @stop.id, rejected.stop_id
    delete session_path
    post session_path, params: { email_address: @admin.email_address, password: "password123" }
    get admin_planning_path(date: @stop.scheduled_date)
    assert_response :success
    assert_includes response.body, admin_sync_operation_path(rejected)
    patch resolve_admin_sync_operation_path(rejected), params: { resolution_reason: "El cierre ya estaba confirmado" }
    assert rejected.reload.resolved_at?
  end

  private

  def build_direct_upload_blob(filename, content_type, content, metadata: {})
    metadata = { rutahoy_company_id: @company.id, rutahoy_uploaded_by_id: @driver.id }.merge(metadata)
    ActiveStorage::Blob.create_and_upload!(
      io: StringIO.new(content),
      filename: filename,
      content_type: content_type,
      metadata: metadata,
      identify: false
    )
  end
end
