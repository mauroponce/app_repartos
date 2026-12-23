require "test_helper"

class DriverSync::ProcessOperationTest < ActiveSupport::TestCase
  module FailingBroadcast
    def call
      raise "falló la transmisión" if Thread.current[:fail_tracking_broadcast]
      super
    end
  end
  DriverSync::BroadcastTrackingUpdate.prepend(FailingBroadcast)
  setup do
    @loc = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Quilmes", latitude: -34.7206, longitude: -58.2546)
    @company = Company.create!(name: "Repartos Sur", province_name: "Buenos Aires")
    @driver = @company.users.create!(name: "Diego", email_address: "diego@test.com", password: "password123", role: "driver")
    @customer = @company.customers.create!(name: "Kiosco", street: "Rivadavia", street_number: "100", locality: @loc)
    @route = @company.delivery_routes.create!(scheduled_date: Date.new(2026, 12, 16), driver: @driver, status: "published")
    @stop = @company.stops.create!(
      scheduled_date: Date.new(2026, 12, 16),
      delivery_route: @route,
      customer: @customer,
      remito_number: "R-123",
      merchandise_summary: "4 cajas",
      amount_to_collect: 25000
    )
  end

  test "processes stop reschedule idempotently by operation_id and creates follow-up stop once" do
    op_uuid = SecureRandom.uuid
    params = {
      operation_id: op_uuid,
      action: "close_stop",
      client_recorded_at: Time.current.iso8601,
      payload: {
        stop_id: @stop.id,
        status: "rescheduled",
        failure_reason: "closed",
        rescheduled_to_date: "2026-12-18",
        driver_notes: "Estaba cerrado"
      }
    }

    first = DriverSync::ProcessOperation.new(user: @driver, params: params).call
    assert_equal "applied", first.operation.status
    assert_equal false, first.idempotent_replay

    # Replay con el mismo operation_id no debe duplicar la parada reprogramada
    second = DriverSync::ProcessOperation.new(user: @driver, params: params).call
    assert_equal true, second.idempotent_replay
    assert_equal first.operation.id, second.operation.id

    @stop.reload
    assert_equal "rescheduled", @stop.status
    assert_equal Date.new(2026, 12, 18), @stop.rescheduled_to_date

    future_stops = @company.stops.for_date(Date.new(2026, 12, 18)).where(customer: @customer)
    assert_equal 1, future_stops.count
    assert_equal "R-123", future_stops.first.remito_number
    assert_equal 25000, future_stops.first.amount_to_collect.to_i
  end

  test "fallo al transmitir no altera el cierre confirmado ni duplica el reintento" do
    operation_id = SecureRandom.uuid
    params = { operation_id: operation_id, action: "close_stop",
      payload: { stop_id: @stop.id, status: "delivered", collected_amount: 5000, payment_method: "cash" } }
    Thread.current[:fail_tracking_broadcast] = true
    first = DriverSync::ProcessOperation.new(user: @driver, params: params).call
    replay = DriverSync::ProcessOperation.new(user: @driver, params: params).call
    assert_equal "applied", first.operation.status
    assert replay.idempotent_replay
    assert_equal first.operation.id, replay.operation.id
    assert_equal "delivered", @stop.reload.status
    assert_equal 5000, @stop.collected_amount.to_i
    assert_equal 1, @company.sync_operations.where(operation_id: operation_id).count
  ensure
    Thread.current[:fail_tracking_broadcast] = nil
  end

  test "visita fallida conserva cobranza y la repetición del UUID no duplica el cierre" do
    operation_id = SecureRandom.uuid
    params = { operation_id: operation_id, action: "close_stop",
      payload: { stop_id: @stop.id, status: "not_delivered", failure_reason: "closed",
        collected_amount: 5000, payment_method: "cash" } }
    first = DriverSync::ProcessOperation.new(user: @driver, params: params).call
    replay = DriverSync::ProcessOperation.new(user: @driver, params: params).call
    assert_equal "applied", first.operation.status
    assert replay.idempotent_replay
    assert_equal 5000, @stop.reload.collected_amount.to_i
    assert_equal 1, @company.sync_operations.where(operation_id: operation_id).count
  end

  test "entrega parcial cierra visita e incidencia una sola vez sin crear reintento" do
    operation_id = SecureRandom.uuid
    params = { operation_id: operation_id, action: "close_stop", payload: {
      stop_id: @stop.id, status: "partially_delivered", pending_packages_count: 2,
      pending_merchandise_summary: "Dos cajas", collected_amount: 5000,
      payment_method: "cash", driver_notes: "Faltó carga", receiver_name: "María"
    } }
    before_stops = @company.stops.count

    first = DriverSync::ProcessOperation.new(user: @driver, params: params).call
    replay = DriverSync::ProcessOperation.new(user: @driver, params: params).call

    assert_equal "applied", first.operation.status
    assert replay.idempotent_replay
    assert_equal "partially_delivered", @stop.reload.status
    assert_equal BigDecimal("5000"), @stop.collected_amount
    assert_equal "cash", @stop.payment_method
    assert_equal "María", @stop.receiver_name
    assert_equal before_stops, @company.stops.count
    incident = @company.incidents.find_by!(operation_id: operation_id)
    assert_equal @stop, incident.stop
    assert_equal "partial", incident.outcome
    assert_equal 2, incident.pending_packages_count
    assert_equal "Dos cajas", incident.pending_merchandise_summary
    assert_equal 1, @company.incidents.where(stop: @stop).count
  end

  test "entrega parcial rechaza faltante vacío o cobro sin medio sin generar incidencia" do
    [ { pending_packages_count: nil, pending_merchandise_summary: nil },
      { pending_packages_count: 1, collected_amount: 100 } ].each do |fields|
      result = DriverSync::ProcessOperation.new(user: @driver, params: {
        operation_id: SecureRandom.uuid, action: "close_stop",
        payload: { stop_id: @stop.id, status: "partially_delivered" }.merge(fields)
      }).call
      assert_equal "rejected", result.operation.status
      assert_equal "pending", @stop.reload.status
      assert_equal 0, @company.incidents.count
    end
  end

  test "cierre offline rechaza cobro sin medio y medio sin cobro" do
    [ { collected_amount: 100 }, { payment_method: "cash" } ].each do |payment|
      result = DriverSync::ProcessOperation.new(user: @driver, params: {
        operation_id: SecureRandom.uuid, action: "close_stop",
        payload: { stop_id: @stop.id, status: "delivered" }.merge(payment)
      }).call
      assert_equal "rejected", result.operation.status
      assert_equal "pending", @stop.reload.status
    end

    result = DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: SecureRandom.uuid, action: "close_stop",
      payload: { stop_id: @stop.id, status: "delivered" }
    }).call
    assert_equal "applied", result.operation.status
    assert_nil @stop.reload.collected_amount
  end

  test "reprogramación con cobranza parcial descuenta sólo lo recibido" do
    result = DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: SecureRandom.uuid, action: "close_stop",
      payload: { stop_id: @stop.id, status: "rescheduled", rescheduled_to_date: "2026-12-18",
        collected_amount: 5000, payment_method: "transfer" }
    }).call
    assert_equal "applied", result.operation.status
    assert_equal 5000, @stop.reload.collected_amount.to_i
    assert_equal 20000, @company.stops.find_by!(customer: @customer, scheduled_date: Date.new(2026, 12, 18)).amount_to_collect.to_i
  end

  test "cobro superior o sin importe previsto requiere confirmación y motivo" do
    payload = { stop_id: @stop.id, status: "delivered", collected_amount: 30000 }
    rejected = DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: SecureRandom.uuid, action: "close_stop", payload: payload
    }).call
    assert_equal "rejected", rejected.operation.status
    assert_equal "pending", @stop.reload.status
    accepted = DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: SecureRandom.uuid, action: "close_stop",
      payload: payload.merge(payment_method: "cash", collection_exception_confirmed: true,
        collection_exception_reason: "Cobré deuda anterior")
    }).call
    assert_equal "applied", accepted.operation.status
    assert_equal 30000, @stop.reload.collected_amount.to_i
    assert_equal "Cobré deuda anterior", @stop.collection_exception_reason
  end

  test "visita sin importe previsto admite cobranza justificada" do
    other = @company.stops.create!(scheduled_date: @stop.scheduled_date,
      delivery_route: @route, customer: @customer, amount_to_collect: nil)
    result = DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: SecureRandom.uuid, action: "close_stop",
      payload: { stop_id: other.id, status: "not_delivered", collected_amount: 300,
        payment_method: "cash", collection_exception_confirmed: true, collection_exception_reason: "Deuda anterior" }
    }).call
    assert_equal "applied", result.operation.status
    assert_equal 300, other.reload.collected_amount.to_i
  end

  test "repartidor no puede cerrar una visita de otra empresa" do
    foreign = Company.create!(name: "Otra distribuidora", province_name: "Buenos Aires")
    foreign_driver = foreign.users.create!(name: "Ajeno", email_address: "foreign-#{SecureRandom.hex(5)}@test.com",
      password: "Password123!", role: "driver")
    foreign_customer = foreign.customers.create!(name: "Ajeno", street: "Mitre", locality: @loc)
    foreign_route = foreign.delivery_routes.create!(scheduled_date: @stop.scheduled_date,
      driver: foreign_driver, status: "published")
    foreign_stop = foreign.stops.create!(scheduled_date: @stop.scheduled_date,
      delivery_route: foreign_route, customer: foreign_customer)
    result = DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: SecureRandom.uuid, action: "close_stop",
      payload: { stop_id: foreign_stop.id, status: "delivered" }
    }).call
    assert_equal "rejected", result.operation.status
    assert_equal "pending", foreign_stop.reload.status
  end

  test "manual reschedule preserves a separate visit when customer has recurrent or closed visit" do
    target = Date.new(2026, 12, 18)
    recurrent = @company.stops.create!(customer: @customer, scheduled_date: target,
      customer_schedule: @company.customer_schedules.create!(customer: @customer, weekday: 5, starts_on: target),
      status: "delivered", remito_number: "R-OTRO", amount_to_collect: 9000,
      collected_amount: 9000, payment_method: "cash", driver_notes: "Otra mercadería")
    pending = @company.stops.create!(customer: @customer, scheduled_date: target,
      status: "pending", remito_number: "R-NUEVO", amount_to_collect: 4000, notes: "Otra obligación")
    result = DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: SecureRandom.uuid, action: "close_stop",
      payload: { stop_id: @stop.id, status: "rescheduled", rescheduled_to_date: target.iso8601,
        collected_amount: 5000, payment_method: "cash", driver_notes: "Quedan tres cajas" }
    }).call
    assert_equal "applied", result.operation.status
    visits = @company.stops.for_date(target).where(customer: @customer).order(:id).to_a
    assert_equal 3, visits.size
    retry_visit = visits.find { |visit| ![ recurrent.id, pending.id ].include?(visit.id) }
    assert_equal "R-123", retry_visit.remito_number
    assert_equal BigDecimal("20000"), retry_visit.amount_to_collect
    assert_includes retry_visit.notes, "Quedan tres cajas"
    assert_equal "delivered", recurrent.reload.status
    assert_equal BigDecimal("9000"), recurrent.collected_amount
    assert_equal "R-NUEVO", pending.reload.remito_number
    assert_equal BigDecimal("4000"), pending.amount_to_collect
    assert_equal "Otra obligación", pending.notes
  end

  test "different UUID cannot overwrite an already closed stop" do
    first_params = {
      operation_id: SecureRandom.uuid,
      action: "close_stop",
      client_recorded_at: Time.current.iso8601,
      payload: {
        stop_id: @stop.id,
        status: "rescheduled",
        failure_reason: "closed",
        rescheduled_to_date: "2026-12-18"
      }
    }
    DriverSync::ProcessOperation.new(user: @driver, params: first_params).call

    second_params = {
      operation_id: SecureRandom.uuid,
      action: "close_stop",
      client_recorded_at: Time.current.iso8601,
      payload: {
        stop_id: @stop.id,
        status: "rescheduled",
        failure_reason: "closed",
        rescheduled_to_date: "2026-12-18",
        driver_notes: "Actualización de nota"
      }
    }
    result = DriverSync::ProcessOperation.new(user: @driver, params: second_params).call
    assert_equal "conflict", result.operation.status
    assert_nil @stop.reload.driver_notes

    future_stops = @company.stops.for_date(Date.new(2026, 12, 18)).where(customer: @customer)
    assert_equal 1, future_stops.count
  end

  test "rejects reschedule when rescheduled_to_date is missing or not after stop scheduled_date" do
    result = DriverSync::ProcessOperation.new(
      user: @driver,
      params: {
        operation_id: SecureRandom.uuid,
        action: "close_stop",
        payload: {
          stop_id: @stop.id,
          status: "rescheduled",
          rescheduled_to_date: "2026-12-16"
        }
      }
    ).call

    assert_equal "rejected", result.operation.status
    assert_match(/posterior/, result.operation.error_message)
    assert_equal "pending", @stop.reload.status
  end

  test "rescues RecordInvalid and records rejected sync operation" do
    result = DriverSync::ProcessOperation.new(
      user: @driver,
      params: {
        operation_id: SecureRandom.uuid,
        action: "close_stop",
        payload: {
          stop_id: @stop.id,
          status: "delivered",
          collected_amount: -100
        }
      }
    ).call

    assert_equal "rejected", result.operation.status
    assert result.operation.error_message.present?
    assert_equal "pending", @stop.reload.status
  end

  test "processes start_route and finish_route" do
    start_res = DriverSync::ProcessOperation.new(
      user: @driver,
      params: {
        operation_id: SecureRandom.uuid,
        action: "start_route",
        payload: { delivery_route_id: @route.id }
      }
    ).call

    assert_equal "applied", start_res.operation.status
    assert_equal "in_progress", @route.reload.status

    finish_res = DriverSync::ProcessOperation.new(
      user: @driver,
      params: {
        operation_id: SecureRandom.uuid,
        action: "finish_route",
        payload: { delivery_route_id: @route.id }
      }
    ).call

    assert_equal "rejected", finish_res.operation.status
    assert_equal "in_progress", @route.reload.status
  end

  test "repeated closure with another UUID preserves payment and first close" do
    first = DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: SecureRandom.uuid, action: "close_stop",
      payload: { stop_id: @stop.id, status: "delivered", collected_amount: 25000, payment_method: "cash" }
    }).call
    assert_equal "applied", first.operation.status

    second = DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: SecureRandom.uuid, action: "close_stop",
      payload: { stop_id: @stop.id, status: "not_delivered", failure_reason: "closed", collected_amount: 0 }
    }).call
    assert_equal "conflict", second.operation.status
    assert_equal "delivered", @stop.reload.status
    assert_equal 25000, @stop.collected_amount.to_i
  end

  test "same operation id cannot replay as another driver" do
    other = @company.users.create!(name: "Otro", email_address: "otro@test.com", password: "password123", role: "driver")
    operation_id = SecureRandom.uuid
    DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: operation_id, action: "start_route", payload: { delivery_route_id: @route.id }
    }).call
    assert_raises(ArgumentError) do
      DriverSync::ProcessOperation.new(user: other, params: {
        operation_id: operation_id, action: "start_route", payload: { delivery_route_id: @route.id }
      }).call
    end
  end

  test "draft routes reject start and stop closures" do
    @route.update!(status: "draft")
    start = DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: SecureRandom.uuid, action: "start_route", payload: { delivery_route_id: @route.id }
    }).call
    close = DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: SecureRandom.uuid, action: "close_stop", payload: { stop_id: @stop.id, status: "delivered" }
    }).call
    assert_equal "rejected", start.operation.status
    assert_equal "rejected", close.operation.status
    assert_equal "pending", @stop.reload.status
  end
end
