require "test_helper"

class LiveTrackingBroadcastTest < ActionDispatch::IntegrationTest
  include ActionCable::TestHelper
  include Turbo::Streams::StreamName

  setup do
    @date = Date.new(2026, 12, 17)
    @locality = Locality.create!(
      province_code: "AR-B",
      province_name: "Buenos Aires",
      name: "Quilmes",
      latitude: -34.7206,
      longitude: -58.2546
    )

    @company = Company.create!(
      name: "Distribuidora Río",
      province_name: "Buenos Aires",
      time_zone: "America/Argentina/Buenos_Aires"
    )
    @other_company = Company.create!(
      name: "Otra Distribuidora",
      province_name: "Buenos Aires"
    )

    @admin = @company.users.create!(
      name: "Admin Río",
      email_address: "admin-live@rutahoy.test",
      password: "password123",
      role: "admin"
    )
    @driver = @company.users.create!(
      name: "Diego Repartidor",
      email_address: "diego-live@rutahoy.test",
      password: "password123",
      role: "driver",
      color: "#2362d4"
    )

    @customer1 = @company.customers.create!(
      name: "Almacén Central",
      street: "Rivadavia",
      street_number: "150",
      locality: @locality,
      latitude: -34.7210,
      longitude: -58.2550,
      location_status: "confirmed"
    )
    @customer2 = @company.customers.create!(
      name: "Panadería Sur",
      street: "Mitre",
      street_number: "420",
      locality: @locality,
      latitude: -34.7230,
      longitude: -58.2570,
      location_status: "confirmed"
    )

    @route = @company.delivery_routes.create!(
      scheduled_date: @date,
      driver: @driver,
      status: "published",
      name: "Ruta Mañana"
    )
    @stop1 = @company.stops.create!(
      scheduled_date: @date,
      delivery_route: @route,
      customer: @customer1,
      position: 1,
      amount_to_collect: 15000
    )
    @stop2 = @company.stops.create!(
      scheduled_date: @date,
      delivery_route: @route,
      customer: @customer2,
      position: 2,
      amount_to_collect: 10000
    )

    @stream_name = stream_name_from(@company.tracking_stream_key(@date))
    @other_stream_name = stream_name_from(@other_company.tracking_stream_key(@date))
  end

  test "broadcast renderiza con la empresa de la visita sin sesión HTTP" do
    Current.reset
    messages = capture_broadcasts(@stream_name) do
      DriverSync::BroadcastTrackingUpdate.new(delivery_route: @route, stop: @stop1).call
    end
    assert_equal 1, messages.size
    assert_includes messages.first.to_s, @customer1.display_name
  end

  test "mapa y tabla conservan fecha y repartidor al cambiar de vista y reportar incidencia" do
    sign_in_as(@admin)
    get admin_planning_path(date: @date, tab: "driver", driver_id: @driver.id)
    assert_response :success
    assert_select "a[href='#{admin_tracking_path(date: @date, driver_id: @driver.id)}']", text: /Ver tabla/
    assert_select "a[href='#{new_admin_incident_path(date: @date.iso8601, return_to: 'planning', driver_id: @driver.id)}']", text: /Reportar incidencia/

    get admin_tracking_path(date: @date, driver_id: @driver.id)
    assert_response :success
    assert_select "a[href='#{admin_planning_path(date: @date, tab: 'driver', driver_id: @driver.id)}']", text: /Ver mapa/
    assert_select "a[href='#{new_admin_incident_path(date: @date.iso8601, return_to: 'tracking', driver_id: @driver.id)}']", text: /Reportar incidencia/
  end

  test "admin tracking and planning views subscribe only to current company signed stream" do
    sign_in_as(@admin)
    expected_signed = Turbo::StreamsChannel.signed_stream_name(@company.tracking_stream_key(@date))
    foreign_signed = Turbo::StreamsChannel.signed_stream_name(@other_company.tracking_stream_key(@date))

    get admin_tracking_path(date: @date.iso8601)
    assert_response :success
    assert_select "turbo-cable-stream-source[signed-stream-name='#{expected_signed}']", count: 1
    assert_not_includes response.body, foreign_signed

    get admin_planning_path(date: @date.iso8601)
    assert_response :success
    assert_select "turbo-cable-stream-source[signed-stream-name='#{expected_signed}']", count: 1
    assert_not_includes response.body, foreign_signed
  end

  test "driver close_stop, start_route and finish_route broadcast live updates while replays and rejections do not" do
    sign_in_as(@driver)

    # 1. start_route emite 1 broadcast actualizando estado a "En curso"
    assert_broadcasts(@stream_name, 1) do
      post driver_sync_operations_path, params: {
        operation_id: SecureRandom.uuid,
        action_type: "start_route",
        client_recorded_at: Time.current.iso8601,
        payload: { delivery_route_id: @route.id }
      }, as: :json
      assert_response :ok
    end
    assert_broadcasts(@other_stream_name, 0)

    # 2. close_stop (delivered) emite 1 broadcast con el estado Entregado, cobro y progreso 1/2 (50%)
    close_op_id = SecureRandom.uuid
    messages = capture_broadcasts(@stream_name) do
      post driver_sync_operations_path, params: {
        operation_id: close_op_id,
        action_type: "close_stop",
        client_recorded_at: Time.current.iso8601,
        payload: {
          stop_id: @stop1.id,
          status: "delivered",
          collected_amount: 15000,
          payment_method: "cash",
          driver_notes: "Recibió encargado"
        }
      }, as: :json
      assert_response :ok
    end

    assert_equal 1, messages.size
    payload_html = messages.first.to_s
    assert_includes payload_html, "tracking-day-totals"
    assert_includes payload_html, "tracking-stop-#{@stop1.id}"
    assert_includes payload_html, "planning_status_delivery_route_#{@route.id}"
    assert_includes payload_html, "status_badge_stop_#{@stop1.id}"
    assert_includes payload_html, "closure_summary_stop_#{@stop1.id}"
    assert_includes payload_html, "planning_map_sync"
    assert_includes payload_html, "1/2 (50%)"
    assert_includes payload_html, "Entregado"
    assert_includes payload_html, "$15.000"
    assert_includes payload_html, "Recibió encargado"

    # 3. Replay idempotente NO vuelve a emitir broadcast
    assert_broadcasts(@stream_name, 0) do
      post driver_sync_operations_path, params: {
        operation_id: close_op_id,
        action_type: "close_stop",
        payload: { stop_id: @stop1.id, status: "delivered" }
      }, as: :json
      assert_response :ok
      assert_equal true, response.parsed_body["idempotent_replay"]
    end

    # 4. Operación rechazada (422) NO emite broadcast
    assert_broadcasts(@stream_name, 0) do
      post driver_sync_operations_path, params: {
        operation_id: SecureRandom.uuid,
        action_type: "close_stop",
        payload: { stop_id: @stop2.id, status: "rescheduled", rescheduled_to_date: @date.iso8601 }
      }, as: :json
      assert_response :unprocessable_entity
    end

    # 5. No se puede finalizar con una parada pendiente.
    assert_broadcasts(@stream_name, 0) do
      post driver_sync_operations_path, params: {
        operation_id: SecureRandom.uuid,
        action_type: "finish_route",
        client_recorded_at: Time.current.iso8601,
        payload: { delivery_route_id: @route.id }
      }, as: :json
      assert_response :unprocessable_entity
    end
    assert_equal "in_progress", @route.reload.status

    # 6. El último cierre finaliza la ruta y actualiza el seguimiento.
    messages = capture_broadcasts(@stream_name) do
      post driver_sync_operations_path, params: {
        operation_id: SecureRandom.uuid,
        action_type: "close_stop",
        payload: { stop_id: @stop2.id, status: "delivered" }
      }, as: :json
      assert_response :ok
    end
    assert_equal 1, messages.size
    assert_includes messages.first.to_s, "Finalizada"
  end

  test "uploading stop evidence broadcasts live update once and skips idempotent replay" do
    sign_in_as(@driver)
    evidence_uuid = SecureRandom.uuid
    close_op_id = SecureRandom.uuid
    post driver_sync_operations_path, params: {
      operation_id: close_op_id,
      action_type: "close_stop",
      payload: { stop_id: @stop1.id, status: "delivered" }
    }, as: :json
    assert_response :ok
    blob = build_png_blob("entrega.png")

    messages = capture_broadcasts(@stream_name) do
      post driver_stop_evidences_path(@stop1), params: {
        evidence_uuid: evidence_uuid,
        operation_id: close_op_id,
        kind: "photo",
        signed_blob_id: blob.signed_id
      }
      assert_response :created
    end

    assert_equal 1, messages.size
    assert_includes messages.first.to_s, "Foto"
    assert_includes messages.first.to_s, "1 evidencia(s)"

    # Replay idempotente de la misma evidencia no emite broadcast
    assert_broadcasts(@stream_name, 0) do
      post driver_stop_evidences_path(@stop1), params: {
        evidence_uuid: evidence_uuid,
        operation_id: close_op_id,
        kind: "photo",
        signed_blob_id: blob.signed_id
      }
      assert_response :ok
      assert_equal true, response.parsed_body["idempotent_replay"]
    end
  end

  private

  def sign_in_as(user)
    post session_path, params: { email_address: user.email_address, password: "password123" }
    assert_response :redirect
  end

  def build_png_blob(filename)
    ActiveStorage::Blob.create_and_upload!(
      io: StringIO.new("\x89PNG\r\n\x1a\nfake-png"),
      filename: filename, content_type: "image/png", identify: false,
      metadata: { rutahoy_company_id: @company.id, rutahoy_uploaded_by_id: @driver.id }
    )
  end
end
