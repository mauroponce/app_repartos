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
      if @params["payload"].is_a?(Hash) && @params["payload"]["payload_version"] == 3 && !op_id.match?(/\A[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\z/i)
        raise ArgumentError, "operation_id debe ser un UUID válido"
      end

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
        begin
          BroadcastTrackingUpdate.new(
            delivery_route: result.operation.delivery_route,
            stop: result.operation.stop
          ).call
        rescue StandardError => e
          Rails.error.report(e, handled: true, context: { sync_operation_id: result.operation.id })
        end
      end

      result
    rescue ActiveRecord::RecordNotUnique
      existing = @company.sync_operations.find_by!(operation_id: op_id)
      raise ArgumentError, "La operación pertenece a otro repartidor" if existing.user_id != @user.id
      Result.new(operation: existing, idempotent_replay: true)
    rescue ActiveRecord::RecordInvalid, ActiveRecord::RangeError, Water::RecordPayment::InvalidPayment, Water::RecordSale::InvalidSale, Water::ApplyClosure::Conflict => e
      rejected_op = @company.sync_operations.new(
        user: @user,
        operation_id: op_id,
        action: action,
        payload: payload,
        client_recorded_at: client_time,
        processed_at: Time.current,
        stop_id: @authorized_stop_id,
        delivery_route_id: @authorized_route_id,
        status: "rejected",
        error_message: e.is_a?(ActiveRecord::RangeError) ? "Un importe o cantidad supera el límite permitido." :
          ((e.respond_to?(:record) ? e.record.errors.full_messages.to_sentence.presence : nil) || e.message)
      )
      rejected_op.save!
      Result.new(operation: rejected_op, idempotent_replay: false)
    end

    private

    def reject_future_route(sync_op, route)
      return false if route.scheduled_date <= Time.current.in_time_zone(@company.time_zone).to_date

      sync_op.status = "rejected"
      sync_op.error_message = "La jornada todavía no comenzó."
      true
    end

    def apply_start_route(sync_op, payload)
      route = @company.delivery_routes.find_by(id: payload["delivery_route_id"], driver_id: @user.id)
      unless route
        sync_op.status = "rejected"
        sync_op.error_message = "Ruta no encontrada o no asignada al repartidor"
        return
      end

      sync_op.delivery_route = route
      route.lock!
      return if reject_future_route(sync_op, route)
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
      return if reject_future_route(sync_op, route)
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
        # Una parada reasignada de la misma empresa sigue disponible para conciliación.
        candidate = @company.stops.find_by(id: payload["stop_id"])
        sync_op.stop = candidate
        sync_op.delivery_route = candidate&.delivery_route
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
      @authorized_stop_id = stop.id
      @authorized_route_id = route.id
      return if reject_future_route(sync_op, route)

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
      allowed_statuses = @company.water_delivery? ? %w[delivered no_purchase partially_delivered not_delivered rescheduled] : %w[delivered partially_delivered not_delivered rescheduled]
      unless allowed_statuses.include?(new_status)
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

      if @company.water_delivery?
        apply_water_visit(sync_op, stop, route, payload, client_time, new_status, rescheduled_date)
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

    def apply_water_visit(sync_op, stop, route, payload, client_time, new_status, rescheduled_date)
      required = DriverSync::DynamicDelivery.required_for_stop?(stop)
      if required && payload["payload_version"] != 3
        sync_op.status = "rejected"
        sync_op.error_message = "Esta visita requiere el cierre dinámico. La operación queda disponible para revisión."
        return
      end
      dynamic = payload["payload_version"] == 3 && required
      if payload["payload_version"] == 3 && !dynamic
        begin
          payload = DriverSync::CatalogClosureAdapter.call(stop: stop, payload: payload)
        rescue DriverSync::CatalogClosureAdapter::PriceConflict => e
          sync_op.status = "conflict"
          sync_op.error_message = e.message
          return
        rescue DriverSync::CatalogClosureAdapter::InvalidPayload => e
          sync_op.status = "rejected"
          sync_op.error_message = e.message
          return
        end
      elsif !dynamic && (payload.key?("product_lines") || payload.key?("container_returns"))
        sync_op.status = "rejected"
        sync_op.error_message = "La versión de cierre dinámico es inválida."
        return
      end
      unless dynamic || payload["payload_version"].to_i == 2
        sync_op.status = "rejected"
        sync_op.error_message = "Actualizá la aplicación para cerrar visitas de agua. La operación queda disponible para revisión."
        return
      end
      if new_status == "partially_delivered" && (!rescheduled_date || rescheduled_date <= stop.scheduled_date)
        sync_op.status = "rejected"
        sync_op.error_message = "Elegí una fecha posterior para completar los bidones pendientes."
        return
      end

      payments = payload["payments"]
      unless payments.is_a?(Hash) && (payments.keys - %w[cash transfer]).empty?
        sync_op.status = "rejected"
        sync_op.error_message = "Indicá los cobros en efectivo y transferencia por separado."
        return
      end
      if payload["collected_amount"].present? || payload["payment_method"].present?
        sync_op.status = "rejected"
        sync_op.error_message = "El cierre de agua no admite el campo de cobro único."
        return
      end
      payment_amounts = payments.filter_map do |method, raw|
        amount = BigDecimal(raw.to_s)
        raise Water::RecordPayment::InvalidPayment, "Importe de #{method} inválido." unless amount >= 0 && amount.round(2) == amount
        [ method, amount ] if amount.positive?
      rescue ArgumentError
        raise Water::RecordPayment::InvalidPayment, "Importe de #{method} inválido."
      end

      stop.customer.lock!
      if payload["water_visit_version"] != stop.water_visit_version && !(dynamic && chained_customer_version?(stop, payload["water_visit_version"]))
        sync_op.status = "conflict"
        sync_op.error_message = "La visita o los datos del cliente cambiaron desde la última descarga. Pedí revisión a administración."
        return
      end
      closure_class = dynamic ? Water::DynamicClosure : Water::ApplyClosure
      closure_options = dynamic ? { validated_visit_version: payload["water_visit_version"] } : {}
      water_closure = closure_class.new(stop: stop, payload: payload, actor: @user, sync_operation: sync_op, **closure_options)
      begin
        water_closure.validate!
      rescue Water::ApplyClosure::Conflict => e
        sync_op.status = "conflict"
        sync_op.error_message = e.message
        return
      end

      sale_value = water_closure.sale_value
      confirmed_due = [ stop.customer.water_account_balance + sale_value, 0.to_d ].max
      projected_due = [ confirmed_due - stop.customer.water_pending_transfers, 0.to_d ].max
      if payment_amounts.sum(&:last) > projected_due &&
          (payload["overpayment_confirmed"] != true || payload["overpayment_reason"].to_s.strip.blank?)
        sync_op.status = "rejected"
        sync_op.error_message = payment_amounts.sum(&:last) > confirmed_due ?
          "Confirmá el saldo a favor y explicá el cobro excedente." :
          "Hay transferencias pendientes que podrían cubrir este saldo. Confirmá el posible cobro duplicado e indicá un motivo."
        return
      end

      stop.update!(
        status: new_status,
        failure_reason: %w[delivered no_purchase partially_delivered].include?(new_status) ? nil : payload["failure_reason"].presence,
        rescheduled_to_date: rescheduled_date,
        collected_amount: nil,
        payment_method: nil,
        receiver_name: payload["receiver_name"].presence,
        driver_notes: payload["driver_notes"].presence,
        completed_at: client_time || Time.current,
        closed_by: @user
      )
      water_closure.apply!
      if dynamic
        sync_op.customer_version_from = customer_version_from(payload["water_visit_version"])
        sync_op.customer_version_to = stop.customer.reload.updated_at
      end
      Water::RecordSale.new(stop: stop, actor: @user).call
      payment_amounts.each do |method, amount|
        Water::RecordPayment.new(customer: stop.customer, stop: stop, actor: @user,
          sync_operation: sync_op, amount: amount, method: method, source: "driver",
          reference: (method == "transfer" ? payload["transfer_reference"] : nil)).call
      end

      retry_stop = if new_status == "rescheduled"
        create_water_retry!(stop, date: rescheduled_date,
          pending_20l: stop.water_planned_20l, pending_12l: stop.water_planned_12l, dynamic: dynamic, rescheduled: true)
      elsif new_status == "partially_delivered" && rescheduled_date.present?
        create_water_retry!(stop, date: rescheduled_date,
          pending_20l: stop.water_pending_20l, pending_12l: stop.water_pending_12l, dynamic: dynamic)
      end
      if %w[partially_delivered not_delivered rescheduled].include?(new_status)
        create_water_incident!(sync_op, stop, route, retry_stop, payload, new_status)
      end

      resolve_linked_incidents_on_delivery!(stop, client_time || Time.current) if %w[delivered no_purchase].include?(new_status)
      event_time = client_time || Time.current
      if route.status == "published"
        route.update!(status: "in_progress", started_at: event_time)
        route.record_event!(kind: "started", description: "Recorrido iniciado por #{@user.name}", actor: @user, occurred_at: event_time)
      end
      if route.stops.where(status: "pending").none? && route.status == "in_progress"
        route.update!(status: "completed", completed_at: event_time)
        route.record_event!(kind: "completed", description: "Todas las visitas cerradas por #{@user.name}", actor: @user, occurred_at: event_time)
      end
      sync_op.status = "applied"
    end

    def customer_version_from(version)
      value = version.to_s.split(/:(?=\d{4}-\d{2}-\d{2}T)/, 2).last
      Time.iso8601(value)
    rescue ArgumentError, TypeError
      nil
    end

    def chained_customer_version?(stop, version)
      stop_part, customer_part = version.to_s.split(/:(?=\d{4}-\d{2}-\d{2}T)/, 2)
      return false unless customer_part && stop_part == stop.updated_at.iso8601(6)
      previous = customer_version_from(version)
      return false unless previous
      @company.sync_operations.joins(:stop).where(user: @user, action: "close_stop", status: "applied",
        customer_version_from: previous, customer_version_to: stop.customer.updated_at,
        stops: { customer_id: stop.customer_id }).exists?
    end

    def create_water_retry!(stop, date:, pending_20l:, pending_12l:, dynamic: false, rescheduled: false)
      raise Water::RecordSale::InvalidSale, "El reintento debe tener una fecha posterior." unless date && date > stop.scheduled_date

      retry_stop = @company.stops.create!(
        scheduled_date: date, customer: stop.customer, status: "pending",
        dynamic_delivery_mode_override: stop.dynamic_delivery_required?,
        water_demand_confirmed: true,
        water_planned_20l: pending_20l, water_planned_12l: pending_12l,
        water_unit_price_20l: stop.water_unit_price_20l,
        water_unit_price_12l: stop.water_unit_price_12l,
        notes: "Reintento de visita ##{stop.id}",
        time_window_mode: stop.time_window_mode,
        preferred_time: stop.preferred_time,
        window_start: stop.window_start, window_end: stop.window_end
      )
      if dynamic
        stop.stop_product_lines.includes(:product).each do |line|
          next if line.product.historical_key.present?
          quantity = rescheduled ? line.planned_quantity : line.pending_quantity
          next unless quantity.positive?
          retry_stop.stop_product_lines.create!(company: @company, product: line.product, product_name: line.product_name,
            sale_unit: line.sale_unit, planned_quantity: quantity, unit_price: line.unit_price,
            returnable_container_type_id: line.returnable_container_type_id, containers_per_unit: line.containers_per_unit,
            container_snapshot_known: line.container_snapshot_known?, operational: false)
        end
      end
      retry_stop
    end

    def create_water_incident!(sync_op, stop, route, retry_stop, payload, status)
      code = if status == "partially_delivered"
        "short"
      else
        { "absent" => "absent", "address_not_found" => "address", "rejected" => "reject" }.fetch(payload["failure_reason"], "other")
      end
      cause = @company.incident_causes.active.find_by(code: code)
      raise Water::RecordSale::InvalidSale, "No hay una causa de incidencia activa para esta visita." unless cause
      notes = payload["driver_notes"].to_s.strip
      if cause.requires_notes? && notes.blank?
        raise Water::RecordSale::InvalidSale, "Indicá una observación para esta incidencia."
      end
      summary = if status == "partially_delivered"
        stop.stop_product_lines.where(operational: true).where("pending_quantity > 0").map { |line| "#{line.pending_quantity} #{line.product_name}" }.join(" y ")
      end
      timestamp = Time.current
      incident = @company.incidents.create!(
        delivery_route: route, stop: stop, rescheduled_stop: retry_stop,
        incident_cause: cause, reported_by: @user, reported_by_name: @user.name,
        reported_by_role: @user.role, driver: @user, driver_name: @user.name,
        driver_color: route.driver_color, vehicle: route.vehicle, vehicle_label: route.vehicle&.display_name,
        scheduled_date: route.scheduled_date, category: cause.category, cause_name: cause.name,
        outcome: status == "partially_delivered" ? "partial" : "not_delivered",
        status: "open", notes: notes.presence,
        pending_merchandise_summary: summary, operation_id: sync_op.operation_id,
        reported_at: timestamp
      )
      incident.incident_events.create!(company: @company, actor: @user, actor_name: @user.name,
        kind: "reported", description: "#{cause.name} informado por #{@user.name}.", occurred_at: timestamp)
      route.record_event!(kind: "incident_reported", description: "Incidencia ##{incident.id} en #{stop.customer.display_name}",
        actor: @user, occurred_at: timestamp, metadata: { incident_id: incident.id })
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
