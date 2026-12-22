module DriverSync
  # Procesamiento idempotente (por operation_id) de operaciones offline-first de la PWA del repartidor.
  class ProcessOperation
    Result = Struct.new(:operation, :idempotent_replay, keyword_init: true)

    def initialize(user:, params:)
      @user = user
      @company = user.company
      @params = params.to_h.deep_stringify_keys
    end

    def call
      op_id = @params["operation_id"].to_s.strip
      raise ArgumentError, "operation_id es obligatorio" if op_id.blank?

      existing = @company.sync_operations.find_by(operation_id: op_id)
      if existing
        raise ArgumentError, "La operación pertenece a otro repartidor" if existing.user_id != @user.id
        return Result.new(operation: existing, idempotent_replay: true)
      end

      action = @params["action"].to_s
      payload = @params["payload"].is_a?(Hash) ? @params["payload"] : {}
      client_time = parse_time(@params["client_recorded_at"])

      result = ActiveRecord::Base.transaction do
        sync_op = @company.sync_operations.new(
          user: @user,
          operation_id: op_id,
          action: action,
          payload: payload,
          client_recorded_at: client_time,
          processed_at: Time.current
        )

        case action
        when "start_route"
          apply_start_route(sync_op, payload)
        when "finish_route"
          apply_finish_route(sync_op, payload)
        when "close_stop"
          apply_close_stop(sync_op, payload, client_time)
        else
          sync_op.status = "rejected"
          sync_op.error_message = "Acción desconocida: #{action}"
        end

        sync_op.save!
        Result.new(operation: sync_op, idempotent_replay: false)
      end

      if !result.idempotent_replay && result.operation.status == "applied" && result.operation.delivery_route.present?
        BroadcastTrackingUpdate.new(
          delivery_route: result.operation.delivery_route,
          stop: result.operation.stop
        ).call
      end

      result
    rescue ActiveRecord::RecordNotUnique
      existing = @company.sync_operations.find_by!(operation_id: op_id)
      raise ArgumentError, "La operación pertenece a otro repartidor" if existing.user_id != @user.id
      Result.new(operation: existing, idempotent_replay: true)
    rescue ActiveRecord::RecordInvalid => e
      rejected_op = @company.sync_operations.new(
        user: @user,
        operation_id: op_id,
        action: action,
        payload: payload,
        client_recorded_at: client_time,
        processed_at: Time.current,
        status: "rejected",
        error_message: e.record.errors.full_messages.to_sentence.presence || e.message
      )
      rejected_op.save
      Result.new(operation: rejected_op, idempotent_replay: false)
    end

    private

    def apply_start_route(sync_op, payload)
      route = @company.delivery_routes.find_by(id: payload["delivery_route_id"], driver_id: @user.id)
      unless route
        sync_op.status = "rejected"
        sync_op.error_message = "Ruta no encontrada o no asignada al repartidor"
        return
      end

      sync_op.delivery_route = route
      unless %w[published in_progress].include?(route.status)
        sync_op.status = route.status == "completed" ? "applied" : "rejected"
        sync_op.error_message = "La ruta todavía no está publicada." if sync_op.status == "rejected"
        return
      end
      if route.status == "published"
        started_time = sync_op.client_recorded_at || Time.current
        route.update!(status: "in_progress", started_at: started_time)
        route.record_event!(
          kind: "started",
          description: "Recorrido iniciado por #{@user.name}",
          actor: @user,
          occurred_at: started_time
        )
      end
      sync_op.status = "applied"
    end

    def apply_finish_route(sync_op, payload)
      route = @company.delivery_routes.find_by(id: payload["delivery_route_id"], driver_id: @user.id)
      unless route
        sync_op.status = "rejected"
        sync_op.error_message = "Ruta no encontrada o no asignada al repartidor"
        return
      end

      sync_op.delivery_route = route
      route.lock!
      unless %w[published in_progress completed].include?(route.status)
        sync_op.status = "rejected"
        sync_op.error_message = "La ruta todavía no está publicada."
        return
      end
      if route.stops.where(status: "pending").exists?
        sync_op.status = "rejected"
        sync_op.error_message = "Quedan paradas pendientes. Cerrá o reasigná todas antes de finalizar."
        return
      end
      if %w[published in_progress].include?(route.status)
        finished_time = sync_op.client_recorded_at || Time.current
        route.update!(status: "completed", completed_at: finished_time)
        route.record_event!(
          kind: "completed",
          description: "Ruta finalizada por #{@user.name}",
          actor: @user,
          occurred_at: finished_time
        )
      end
      sync_op.status = "applied"
    end

    def apply_close_stop(sync_op, payload, client_time)
      stop = @company.stops.joins(:delivery_route)
        .where(delivery_routes: { driver_id: @user.id })
        .find_by(id: payload["stop_id"])

      unless stop
        sync_op.status = "rejected"
        sync_op.error_message = "Parada no encontrada o no pertenece a una ruta del repartidor"
        return
      end

      stop.lock!
      route = stop.delivery_route
      unless route && route.driver_id == @user.id
        sync_op.status = "rejected"
        sync_op.error_message = "La parada ya no pertenece a tu ruta."
        return
      end
      route.lock!
      sync_op.stop = stop
      sync_op.delivery_route = route

      if stop.closed? || stop.status == "skipped"
        sync_op.status = "conflict"
        sync_op.error_message = "La parada ya tiene un cierre confirmado. Pedí una corrección a administración."
        return
      end
      unless %w[published in_progress].include?(route.status) && route.driver_id == @user.id
        sync_op.status = "rejected"
        sync_op.error_message = "La ruta ya no admite cierres de paradas."
        return
      end

      new_status = payload["status"].to_s
      unless %w[delivered partially_delivered not_delivered rescheduled].include?(new_status)
        sync_op.status = "rejected"
        sync_op.error_message = "Estado de cierre inválido: #{new_status}"
        return
      end

      rescheduled_date = parse_date(payload["rescheduled_to_date"])
      if new_status == "rescheduled" && (rescheduled_date.blank? || rescheduled_date <= stop.scheduled_date)
        sync_op.status = "rejected"
        sync_op.error_message = "La fecha de reprogramación debe ser posterior a la fecha de la parada."
        return
      end

      collected_amount = payload["collected_amount"].presence
      exception_reason = payload["collection_exception_reason"].to_s.strip.presence
      if collected_amount.present? && collected_amount.to_d.positive? &&
          (stop.amount_to_collect.nil? || collected_amount.to_d > stop.amount_to_collect.to_d) &&
          (payload["collection_exception_confirmed"] != true || exception_reason.blank?)
        sync_op.status = "rejected"
        sync_op.error_message = "Confirmá el cobro superior o no previsto e indicá un motivo."
        return
      end

      water_closure = Water::ApplyClosure.new(stop: stop, payload: payload, actor: @user, sync_operation: sync_op)
      stop.customer.lock! if @company.water_enabled?
      begin
        water_closure.validate!
      rescue Water::ApplyClosure::Conflict => e
        sync_op.status = "conflict"
        sync_op.error_message = e.message
        return
      end

      if new_status == "partially_delivered"
        report_partial_delivery(sync_op, stop, route, payload)
        water_closure.apply! if sync_op.status == "applied"
        return
      end

      stop.update!(
        status: new_status,
        failure_reason: new_status == "delivered" ? nil : payload["failure_reason"].presence,
        rescheduled_to_date: new_status == "rescheduled" ? rescheduled_date : nil,
        collected_amount: collected_amount,
        collection_exception_reason: exception_reason,
        payment_method: payload["payment_method"].presence,
        receiver_name: payload["receiver_name"].presence,
        driver_notes: payload["driver_notes"].presence,
        recorded_latitude: payload["recorded_latitude"].presence,
        recorded_longitude: payload["recorded_longitude"].presence,
        completed_at: client_time || Time.current,
        closed_by: @user
      )
      water_closure.apply!

      # Cada cierre reprogramado conserva su propia visita; el operation_id evita duplicados por reintento.
      if new_status == "rescheduled" && rescheduled_date.present? && rescheduled_date > stop.scheduled_date
          retry_stop = @company.stops.create!(
            scheduled_date: rescheduled_date,
            customer: stop.customer,
            customer_schedule: nil,
            status: "pending",
            remito_number: stop.remito_number,
            merchandise_summary: stop.merchandise_summary,
            packages_count: stop.packages_count,
            weight_kg: stop.weight_kg,
            amount_to_collect: stop.amount_to_collect.nil? ? nil : [ stop.amount_to_collect.to_d - stop.collected_amount.to_d, 0.to_d ].max,
            water_planned_20l: stop.water_planned_20l,
            water_planned_12l: stop.water_planned_12l,
            water_unit_price_20l: stop.water_unit_price_20l,
            water_unit_price_12l: stop.water_unit_price_12l,
            notes: [ "Reprogramada del #{stop.scheduled_date.strftime('%d/%m')}", stop.driver_notes, stop.notes ].compact_blank.join(" · "),
            time_window_mode: stop.time_window_mode,
            preferred_time: stop.preferred_time,
            window_start: stop.window_start,
            window_end: stop.window_end
          )
          Deliveries::CarryToVisit.new(source_stop: stop, target_stop: retry_stop).call
      end

      if new_status == "delivered"
        resolve_linked_incidents_on_delivery!(stop, client_time || Time.current)
      end

      # Transición automática de la ruta a in_progress o completed
      event_time = client_time || Time.current
      if route.status == "published"
        route.update!(status: "in_progress", started_at: event_time)
        route.record_event!(
          kind: "started",
          description: "Recorrido iniciado por #{@user.name}",
          actor: @user,
          occurred_at: event_time
        )
      end
      if route.stops.where(status: "pending").none? && route.status == "in_progress"
        route.update!(status: "completed", completed_at: event_time)
        route.record_event!(
          kind: "completed",
          description: "Todas las paradas cerradas por #{@user.name}",
          actor: @user,
          occurred_at: event_time
        )
      end

      sync_op.status = "applied"
    end

    def report_partial_delivery(sync_op, stop, route, payload)
      cause = @company.incident_causes.active.find_by(code: "short", category: "goods")
      unless cause
        sync_op.status = "rejected"
        sync_op.error_message = "No hay una causa activa para registrar la entrega parcial. Avisá a administración."
        return
      end

      pending_summary = payload["pending_merchandise_summary"].presence
      if pending_summary.blank? && @company.water_enabled?
        pending_summary = [
          ("#{stop.water_planned_20l - payload['water_delivered_20l'].to_i} bidones de 20 L" if stop.water_planned_20l > payload["water_delivered_20l"].to_i),
          ("#{stop.water_planned_12l - payload['water_delivered_12l'].to_i} bidones de 12 L" if stop.water_planned_12l > payload["water_delivered_12l"].to_i)
        ].compact.join(" y ").presence
      end

      result = Incidents::ReportIncident.new(company: @company, actor: @user, broadcast: false, params: {
        delivery_route_id: route.id,
        stop_id: stop.id,
        incident_cause_id: cause.id,
        outcome: "partial",
        pending_packages_count: payload["pending_packages_count"],
        pending_merchandise_summary: pending_summary,
        collected_amount: payload["collected_amount"],
        payment_method: payload["payment_method"],
        collection_exception_confirmed: payload["collection_exception_confirmed"],
        collection_exception_reason: payload["collection_exception_reason"],
        notes: payload["driver_notes"],
        latitude: payload["recorded_latitude"],
        longitude: payload["recorded_longitude"],
        operation_id: sync_op.operation_id
      }).call
      unless result.success?
        sync_op.status = "rejected"
        sync_op.error_message = result.error
        return
      end

      stop.update!(receiver_name: payload["receiver_name"].presence,
        recorded_latitude: payload["recorded_latitude"].presence,
        recorded_longitude: payload["recorded_longitude"].presence)
      sync_op.status = "applied"
    end

    def parse_time(val)
      return nil if val.blank?
      Time.zone.parse(val.to_s)
    rescue ArgumentError
      nil
    end

    def parse_date(val)
      return nil if val.blank?
      Date.parse(val.to_s)
    rescue ArgumentError
      nil
    end

    def resolve_linked_incidents_on_delivery!(stop, timestamp)
      open_incidents = @company.incidents.active_cases.where(rescheduled_stop_id: stop.id)
        .or(@company.incidents.active_cases.where(stop_id: stop.id, outcome: "pending_visit"))

      open_incidents.find_each do |incident|
        is_retry = incident.rescheduled_stop_id == stop.id
        incident.update!(status: "resolved", resolved_at: timestamp)
        incident.incident_events.create!(
          company: @company,
          actor: @user,
          actor_name: @user.name,
          kind: "resolved",
          description: is_retry ? "Reintento entregado y completado por #{@user.name}." : "Parada completada luego del aviso por #{@user.name}.",
          occurred_at: timestamp
        )
      end
    end
  end
end
