require "test_helper"

class DriverPwaSyncTest < ActionDispatch::IntegrationTest
  setup do
    @loc = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Quilmes", latitude: -34.7206, longitude: -58.2546)
    @company = Company.create!(name: "Repartos Sur", province_name: "Buenos Aires")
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
    assert_equal "in_progress", @route.reload.status

    op_id = SecureRandom.uuid
    post driver_sync_operations_path, params: {
      operation_id: op_id,
      action_type: "close_stop",
      client_recorded_at: Time.current.iso8601,
      payload: { stop_id: @stop.id, status: "delivered", collected_amount: 15000 }
    }, as: :json
    assert_response :ok
    assert_equal "delivered", @stop.reload.status
    assert_equal "completed", @route.reload.status

    # Replay idempotente
    post driver_sync_operations_path, params: {
      operation_id: op_id,
      action_type: "close_stop",
      payload: { stop_id: @stop.id, status: "delivered" }
    }, as: :json
    assert_response :ok
    assert_equal true, response.parsed_body["idempotent_replay"]

    # Rechazo 422 por fecha de reprogramación inválida
    post driver_sync_operations_path, params: {
      operation_id: SecureRandom.uuid,
      action_type: "close_stop",
      payload: { stop_id: @stop.id, status: "rescheduled", rescheduled_to_date: "2026-12-16" }
    }, as: :json
    assert_response :unprocessable_entity
    assert_equal "rejected", response.parsed_body["status"]
    assert response.parsed_body["error_message"].present?
  end

  test "stop_evidences uploads photo, replaces signature, validates file and returns 404 for unknown stop" do
    photo = build_uploaded_file("foto.png", "image/png", "\x89PNG\r\n\x1a\nfake-png")
    ev_uuid = SecureRandom.uuid

    post driver_stop_evidences_path(@stop), params: {
      evidence_uuid: ev_uuid,
      operation_id: SecureRandom.uuid,
      kind: "photo",
      file: photo
    }
    assert_response :created
    assert_equal false, response.parsed_body["idempotent_replay"]
    assert StopEvidence.find_by!(evidence_uuid: ev_uuid).file.attached?

    # Replay idempotente
    post driver_stop_evidences_path(@stop), params: {
      evidence_uuid: ev_uuid,
      operation_id: SecureRandom.uuid,
      kind: "photo",
      file: build_uploaded_file("foto.png", "image/png", "\x89PNG\r\n\x1a\nfake-png")
    }
    assert_response :ok
    assert_equal true, response.parsed_body["idempotent_replay"]

    # Tipo de archivo inválido -> 422 sin dejar registro huérfano
    bad_uuid = SecureRandom.uuid
    post driver_stop_evidences_path(@stop), params: {
      evidence_uuid: bad_uuid,
      operation_id: SecureRandom.uuid,
      kind: "photo",
      file: build_uploaded_file("nota.txt", "text/plain", "hola")
    }
    assert_response :unprocessable_entity
    assert_nil StopEvidence.find_by(evidence_uuid: bad_uuid)

    # Firma: segunda firma en la misma parada reemplaza la existente
    sig1_uuid = SecureRandom.uuid
    sig2_uuid = SecureRandom.uuid
    post driver_stop_evidences_path(@stop), params: {
      evidence_uuid: sig1_uuid,
      operation_id: SecureRandom.uuid,
      kind: "signature",
      file: build_uploaded_file("firma1.png", "image/png", "\x89PNG\r\n\x1a\nsig1")
    }
    assert_response :created

    post driver_stop_evidences_path(@stop), params: {
      evidence_uuid: sig2_uuid,
      operation_id: SecureRandom.uuid,
      kind: "signature",
      file: build_uploaded_file("firma2.png", "image/png", "\x89PNG\r\n\x1a\nsig2")
    }
    assert_response :created
    assert_equal 1, @stop.stop_evidences.where(kind: "signature").count
    assert_equal sig2_uuid, @stop.stop_evidences.find_by!(kind: "signature").evidence_uuid

    # Parada de otro repartidor -> 404
    other_route = @company.delivery_routes.create!(scheduled_date: Date.new(2026, 12, 16), driver: @other_driver, status: "published")
    other_stop = @company.stops.create!(scheduled_date: Date.new(2026, 12, 16), delivery_route: other_route, customer: @customer)
    post driver_stop_evidences_path(other_stop), params: {
      evidence_uuid: SecureRandom.uuid,
      operation_id: SecureRandom.uuid,
      kind: "photo",
      file: build_uploaded_file("foto.png", "image/png", "\x89PNG\r\n\x1a\nfake")
    }
    assert_response :not_found
  end

  private

  def build_uploaded_file(filename, content_type, content)
    tmp = Tempfile.new([ File.basename(filename, ".*"), File.extname(filename) ])
    tmp.binmode
    tmp.write(content)
    tmp.rewind
    Rack::Test::UploadedFile.new(tmp.path, content_type, true, original_filename: filename)
  end
end
