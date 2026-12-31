module DriverSync
  # Procesamiento idempotente (por operation_id) de operaciones offline-first de la PWA del repartidor.
  class ProcessOperation
    Result = Struct.new(:operation, :idempotent_replay, keyword_init: true)
    OpportunityRejected = Class.new(StandardError)

    def initialize(user:, params:)
      @user = user
      @company = user.company
      @params = params.to_h.deep_stringify_keys
    end

    def call
      op_id = @params["operation_id"].to_s.strip
      raise ArgumentError, "operation_id es obligatorio" if op_id.blank?
      requires_uuid = %w[confirm_visit reopen_visit postpone_stop cancel_postponement create_order create_sale collect_payment create_customer create_schedule create_visit replenish_load mark_commercial_opportunity].include?(@params["action"].to_s) ||
        (@params["payload"].is_a?(Hash) && @params["payload"]["payload_version"] == 3)
      if requires_uuid && !op_id.match?(/\A[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\z/i)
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

        if @company.driver_visit_only? && (
          action == "close_stop" && !visit_only_exception?(payload) ||
          %w[create_order create_sale collect_payment replenish_load mark_commercial_opportunity].include?(action)
        )
          sync_op.status = "rejected"
          sync_op.error_message = "La empresa solo registra visitas. Actualizá la jornada."
        else
        case action
        when "start_route"
          apply_start_route(sync_op, payload)
        when "finish_route"
          apply_finish_route(sync_op, payload)
        when "close_stop"
          apply_close_stop(sync_op, payload, client_time)
          if sync_op.status == "applied" && sync_op.stop && sync_op.stop.stop_product_lines.where(operational: true, delivered_quantity: 1..).exists?
            attribute_commercial_opportunity(payload, sync_op.stop, "close_stop")
          end
        when "postpone_stop"
          apply_postpone_stop(sync_op, payload, client_time)
        when "cancel_postponement"
          apply_cancel_postponement(sync_op, payload)
        when "confirm_visit"
          apply_confirm_visit(sync_op, payload, client_time)
        when "reopen_visit"
          apply_reopen_visit(sync_op, payload)
        when "create_order", "create_sale"
          apply_opportunity(sync_op, payload, action, client_time)
        when "collect_payment"
          DriverSync::CollectPayment.new(company: @company, user: @user, sync_operation: sync_op, payload: payload).call
        when "create_customer"
          DriverSync::CreateCustomer.new(company: @company, user: @user, sync_operation: sync_op, payload: payload).call
        when "create_schedule"
          DriverSync::CreateSchedule.new(company: @company, user: @user, sync_operation: sync_op, payload: payload).call
        when "create_visit"
          DriverSync::CreateVisit.new(company: @company, user: @user, sync_operation: sync_op, payload: payload).call
        when "replenish_load"
          apply_replenish_load(sync_op, payload)
        when "mark_commercial_opportunity"
          apply_mark_commercial_opportunity(sync_op, payload)
        else
          sync_op.status = "rejected"
          sync_op.error_message = "Acción desconocida: #{action}"
        end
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
      if !result.idempotent_replay && result.operation.action == "create_customer" && result.operation.status == "applied" &&
          result.operation.customer&.location_status == "unlocated"
        DriverCustomerGeocodingJob.perform_later(result.operation.customer_id)
      end
      if !result.idempotent_replay && result.operation.action == "create_schedule" && result.operation.status == "applied"
        begin
          Planning::SyncCustomerToday.new(customer: result.operation.customer).call
        rescue StandardError => e
          Rails.error.report(e, handled: true, context: { sync_operation_id: result.operation.id })
          PrepareDeliveryDayJob.perform_later(@company.id, Time.current.in_time_zone(@company.time_zone).to_date.iso8601)
        end
      end
      if !result.idempotent_replay && result.operation.action == "create_visit" && result.operation.status == "applied"
        begin
          Planning::RefreshRoutes.call(routes: [ result.operation.delivery_route ], inserted_stops: [ result.operation.stop ])
        rescue StandardError => e
          Rails.error.report(e, handled: true, context: { sync_operation_id: result.operation.id })
        end
      end
      schedule_report_refresh(result.operation) unless result.idempotent_replay

      result
    rescue ActiveRecord::RecordNotUnique
      existing = @company.sync_operations.find_by!(operation_id: op_id)
      raise ArgumentError, "La operación pertenece a otro repartidor" if existing.user_id != @user.id
      Result.new(operation: existing, idempotent_replay: true)
    rescue ActiveRecord::RecordInvalid, ActiveRecord::RangeError, Water::RecordPayment::InvalidPayment, Water::RecordSale::InvalidSale,
      Water::ApplyClosure::Conflict, DriverSync::CreateOpportunity::InvalidOpportunity,
      DriverSync::CollectPayment::InvalidCollection, DriverSync::CreateCustomer::InvalidCustomer,
      DriverSync::CreateSchedule::InvalidSchedule, DriverSync::CreateVisit::InvalidVisit,
      Water::RecordRouteLoad::InvalidLoad, OpportunityRejected => e
      rejected_op = @company.sync_operations.new(
        user: @user,
        operation_id: op_id,
        action: action,
        payload: e.is_a?(DriverSync::CreateCustomer::PotentialDuplicate) ?
          payload.merge("duplicate_candidate_ids" => e.customer_ids) : payload,
        client_recorded_at: client_time,
        processed_at: Time.current,
        stop_id: @authorized_stop_id,
        delivery_route_id: @authorized_route_id,
        status: "rejected",
        error_message: e.is_a?(ActiveRecord::RangeError) ? "Un importe o cantidad supera el límite permitido." :
          ((e.respond_to?(:record) ? e.record.errors.full_messages.to_sentence.presence : nil) || e.message)
      )
      rejected_op.save!
      schedule_report_refresh(rejected_op)
      Result.new(operation: rejected_op, idempotent_replay: false)
    end

    private

    def visit_only_exception?(payload)
      return false unless %w[not_delivered rescheduled].include?(payload["status"].to_s)
      return false if %w[water_delivered_20l water_delivered_12l water_returned_20l water_returned_12l collected_amount].any? { |key| nonzero_visit_only_value?(payload[key]) }
      return false if payload["payments"].present? && !payload["payments"].is_a?(Hash)
      return false if payload["payments"].is_a?(Hash) && payload["payments"].values.any? { |value| nonzero_visit_only_value?(value) }
      return false if payload["product_lines"].present? || payload["container_returns"].present?

      true
    end

    def nonzero_visit_only_value?(value)
      value.present? && BigDecimal(value.to_s) != 0
    rescue ArgumentError
      true
    end

    def apply_confirm_visit(sync_op, payload, client_time)
      unless @company.driver_visit_only?
        sync_op.status = "rejected"
        sync_op.error_message = "Esta empresa requiere registrar el resultado de cada visita."
        return
      end
      stop = @company.stops.find_by(id: payload["stop_id"])
      unless stop
        sync_op.status = "rejected"
        sync_op.error_message = "La visita ya no está disponible."
        return
      end

      stop.lock!
      route = stop.delivery_route
      sync_op.stop = stop
      sync_op.delivery_route = route
      unless route && route.driver_id == @user.id
        sync_op.status = "rejected"
        sync_op.error_message = "La visita fue reasignada. Actualizá la jornada."
        return
      end
      route.lock!
      return if reject_future_route(sync_op, route)
      unless route.status.in?(%w[published in_progress]) && stop.status == "pending" &&
          (stop.postponed_at.nil? || payload["revisit_confirmed"] == true)
        sync_op.status = "conflict"
        sync_op.error_message = "La visita cambió o tiene un repaso pendiente. Actualizá la jornada."
        return
      end
      unless payload["visit_version"].to_s == stop.updated_at.iso8601(6)
        sync_op.status = "conflict"
        sync_op.error_message = "La visita cambió desde que la descargaste. Revisala antes de confirmar."
        return
      end

      event_time = client_time || Time.current
      stop.update!(status: "visited", completed_at: event_time, closed_by: @user)
      sync_op.payload = payload.merge("result_visit_version" => stop.updated_at.iso8601(6))
      if route.status == "published"
        route.update!(status: "in_progress", started_at: event_time)
        route.record_event!(kind: "started", description: "Recorrido iniciado por #{@user.name}", actor: @user, occurred_at: event_time)
      end
      if route.stops.where(status: "pending").none?
        route.update!(status: "completed", completed_at: event_time)
        route.record_event!(kind: "completed", description: "Todas las visitas resueltas por #{@user.name}", actor: @user, occurred_at: event_time)
      end
      sync_op.status = "applied"
    end

    def apply_reopen_visit(sync_op, payload)
      stop = @company.stops.find_by(id: payload["stop_id"])
      unless stop
        sync_op.status = "rejected"
        sync_op.error_message = "La visita ya no está disponible."
        return
      end
      stop.lock!
      route = stop.delivery_route
      sync_op.stop = stop
      sync_op.delivery_route = route
      unless route && route.driver_id == @user.id && stop.closed_by_id == @user.id
        sync_op.status = "rejected"
        sync_op.error_message = "La visita ya no está asignada a tu recorrido."
        return
      end
      route.lock!
      source = @company.sync_operations.find_by(operation_id: payload["source_operation_id"]) if payload["source_operation_id"].present?
      source_is_visit = source&.action == "confirm_visit"
      source_is_empty_no_purchase = source&.action == "close_stop" && source.payload["status"] == "no_purchase" &&
        source.payload["quick_no_purchase"] == true
      if payload["source_operation_id"].present? && !(source&.user_id == @user.id && source&.stop_id == stop.id &&
          (source_is_visit || source_is_empty_no_purchase) && source.status == "applied")
        sync_op.status = "conflict"
        sync_op.error_message = "La visita original no pudo confirmarse. Revisá la jornada."
        return
      end
      expected_version = source ? source.payload["result_visit_version"].to_s : payload["visit_version"].to_s
      empty_no_purchase = stop.status == "no_purchase" && source_is_empty_no_purchase &&
        stop.water_delivered_20l.zero? && stop.water_delivered_12l.zero? &&
        stop.water_returned_20l.zero? && stop.water_returned_12l.zero? &&
        stop.stop_product_lines.where("delivered_quantity > 0").none? &&
        stop.water_payments.none? && stop.water_account_entries.none? &&
        stop.water_container_movements.none? && stop.stop_evidences.none? && stop.incidents.none?
      if !(stop.status == "visited" || empty_no_purchase) || route.status == "cancelled" || route.route_reconciliation.present? ||
          expected_version != stop.updated_at.iso8601(6)
        sync_op.status = "conflict"
        sync_op.error_message = "La visita cambió o el recorrido ya fue rendido. Pedí la corrección a administración."
        return
      end
      stop.update!(status: "pending", completed_at: nil, closed_by: nil, failure_reason: nil,
        rescheduled_to_date: nil)
      if route.status == "completed"
        route.update!(status: "in_progress", completed_at: nil)
        route.record_event!(kind: "stop_corrected", description: "Visita reabierta por #{@user.name}", actor: @user)
      end
      sync_op.status = "applied"
    end

    def apply_postpone_stop(sync_op, payload, client_time)
      stop = @company.stops.find_by(id: payload["stop_id"])
      unless stop
        sync_op.status = "rejected"
        sync_op.error_message = "La visita no está disponible."
        return
      end
      stop.lock!
      route = stop.delivery_route
      sync_op.stop = stop
      sync_op.delivery_route = route
      unless route && route.driver_id == @user.id
        sync_op.status = "rejected"
        sync_op.error_message = "La visita fue reasignada. Actualizá la jornada antes de volver a posponerla."
        return
      end
      route.lock!
      @authorized_stop_id = stop.id
      @authorized_route_id = route.id
      return if reject_future_route(sync_op, route)
      unless stop.status == "pending"
        sync_op.status = "conflict"
        sync_op.error_message = "La visita ya tiene un resultado. El repaso no modificó ese cierre."
        return
      end
      unless route.status.in?(%w[published in_progress])
        sync_op.status = "rejected"
        sync_op.error_message = "La ruta ya no admite repasos."
        return
      end

      suggested = payload["suggested_time"].to_s.strip
      unless suggested.blank? || suggested.match?(/\A(?:[01]\d|2[0-3]):[0-5]\d\z/)
        sync_op.status = "rejected"
        sync_op.error_message = "El horario sugerido no es válido."
        return
      end
      reason = payload["reason"].to_s.strip.presence
      if reason && reason.length > 500
        sync_op.status = "rejected"
        sync_op.error_message = "El motivo no puede superar 500 caracteres."
        return
      end
      next_position = route.stops.maximum(:position).to_i + 1
      before = { "before_position" => stop.position, "before_postponed_at" => stop.postponed_at&.iso8601(6),
        "before_postponement_reason" => stop.postponement_reason, "before_postponement_time" => stop.postponement_time,
        "before_postponement_count" => stop.postponement_count, "before_visit_version" => stop.updated_at.iso8601(6) }
      # El repaso no modifica precios ni productos; se conserva la versión comercial descargada
      # para que un cierre offline posterior pueda sincronizarse en el mismo orden.
      stop.update_columns(position: next_position, postponed_at: client_time || Time.current,
        postponement_reason: reason, postponement_time: suggested.presence,
        postponement_count: stop.postponement_count + 1)
      sync_op.payload = payload.merge(before, "result_position" => next_position,
        "result_postponed_at" => stop.postponed_at.iso8601(6))
      if route.status == "published"
        event_time = client_time || Time.current
        route.update!(status: "in_progress", started_at: event_time)
        route.record_event!(kind: "started", description: "Recorrido iniciado por #{@user.name}", actor: @user, occurred_at: event_time)
      end
      sync_op.status = "applied"
    end

    def apply_cancel_postponement(sync_op, payload)
      stop = @company.stops.find_by(id: payload["stop_id"])
      source = @company.sync_operations.find_by(operation_id: payload["source_operation_id"])
      sync_op.stop = stop
      sync_op.delivery_route = stop&.delivery_route
      unless stop && source && source.user_id == @user.id && source.stop_id == stop.id &&
          source.action == "postpone_stop" && source.status == "applied"
        sync_op.status = "conflict"
        sync_op.error_message = "El repaso original no está disponible. Actualizá la jornada."
        return
      end
      stop.lock!
      route = stop.delivery_route
      route&.lock!
      original = source.payload
      unless route && route.driver_id == @user.id && route.status.in?(%w[published in_progress]) &&
          route.route_reconciliation.nil? && stop.status == "pending" &&
          stop.updated_at.iso8601(6) == original["before_visit_version"] &&
          stop.position == original["result_position"] &&
          stop.postponed_at&.iso8601(6) == original["result_postponed_at"] &&
          stop.postponement_count == original["before_postponement_count"].to_i + 1
        sync_op.status = "conflict"
        sync_op.error_message = "La visita cambió o el repaso ya fue resuelto. Actualizá la jornada."
        return
      end
      stop.update_columns(position: original["before_position"],
        postponed_at: original["before_postponed_at"],
        postponement_reason: original["before_postponement_reason"],
        postponement_time: original["before_postponement_time"],
        postponement_count: original["before_postponement_count"])
      sync_op.status = "applied"
    end

    def schedule_report_refresh(operation)
      return unless @company.water_delivery?

      dates = [ operation.processed_at.in_time_zone(@company.time_zone).to_date,
        operation.client_recorded_at&.in_time_zone(@company.time_zone)&.to_date,
        operation.delivery_route&.scheduled_date, operation.stop&.scheduled_date ].compact.uniq
      dates.each do |date|
        if @company.intelligent_reports.where("period_start <= ? AND period_end >= ?", date, date).exists?
          RefreshIntelligentReportsJob.perform_later(@company.id, date)
        end
      end
    rescue StandardError => error
      Rails.error.report(error, handled: true, context: { sync_operation_id: operation.id })
    end

    def apply_mark_commercial_opportunity(sync_op, payload)
      unless @company.water_delivery? && @user.driver? && @user.active?
        raise OpportunityRejected, "Las sugerencias no están habilitadas para este repartidor."
      end
      return sync_op.status = "applied" unless @company.commercial_suggestions_enabled?

      item = @company.commercial_opportunities.find_by(id: payload["commercial_opportunity_id"])
      return sync_op.status = "applied" unless item

      status = payload["status"].to_s
      raise OpportunityRejected, "Estado de sugerencia inválido." unless status.in?(%w[contacted dismissed])
      today = Time.current.in_time_zone(@company.time_zone).to_date
      observed = Date.iso8601(payload["observed_date"].presence || today.iso8601)
      raise OpportunityRejected, "La jornada de la sugerencia no es válida." unless observed.between?(today - 90.days, today)
      routes = @company.delivery_routes.where(driver_id: @user.id, scheduled_date: observed).visible_to_driver
      points = @company.stops.where(delivery_route_id: routes.select(:id)).includes(:customer).filter_map(&:coordinates)
      assigned = @company.stops.where(delivery_route_id: routes.select(:id), customer_id: item.customer_id).exists?
      distance = item.customer.navigation_coordinates? && points.filter_map { |point| Routing::DistanceCalculator.haversine_km(point, item.customer.coordinates) }.min
      raise OpportunityRejected, "La sugerencia no corresponde a tu recorrido." unless assigned || (distance && distance <= 3)

      if item.status.in?(%w[pending contacted]) && item.source_signature == payload["source_signature"]
        item.update!(status: status, handled_by: @user, handled_at: Time.current)
      end
      sync_op.customer = item.customer
      sync_op.status = "applied"
    rescue ArgumentError
      raise OpportunityRejected, "La jornada de la sugerencia no es válida."
    end

    def apply_replenish_load(sync_op, payload)
      route = @company.delivery_routes.where(driver_id: @user.id, status: %w[published in_progress completed])
        .find_by(id: payload["delivery_route_id"])
      raise Water::RecordRouteLoad::InvalidLoad, "Elegí una ruta asignada." unless route
      route.lock!
      raise Water::RecordRouteLoad::InvalidLoad, "La jornada todavía no comenzó." if
        route.scheduled_date > Time.current.in_time_zone(@company.time_zone).to_date
      sync_op.delivery_route = route
      sync_op.status = "applied"
      sync_op.save!
      Water::RecordRouteLoad.new(route: route, actor: @user, kind: payload["kind"].presence || "replenishment",
        items: payload["items"], origin: payload["origin"], reason: payload["reason"],
        sync_operation: sync_op, occurred_at: sync_op.client_recorded_at || Time.current).call
    end

    def check_route_load(sync_op, stop, payload)
      return true if @company.load_control_mode == "off"

      quantities = if payload["product_lines"].is_a?(Array)
        payload["product_lines"].to_h { |line| [ line["product_id"].to_i, line["delivered_quantity"].to_i ] }
      else
        @company.products.where(historical_key: %w[water_20l water_12l]).to_h do |product|
          [ product.id, payload["water_delivered_#{product.historical_key.delete_prefix('water_')}"].to_i ]
        end
      end
      shortages = Water::RouteLoad.new(stop.delivery_route).shortages_for(quantities)
      return true if shortages.empty?

      sync_op.load_warnings = shortages
      return true if @company.load_control_mode == "informative"

      sync_op.status = "rejected"
      sync_op.error_message = "La venta supera la carga disponible: #{shortages.map { |item| item[:name] }.join(', ')}. Pedí una reposición."
      false
    end

    def apply_opportunity(sync_op, payload, action, client_time)
      stop, closure = DriverSync::CreateOpportunity.new(company: @company, user: @user, payload: payload, action: action,
        recorded_at: client_time).call
      sync_op.stop = stop
      sync_op.customer = stop.customer
      sync_op.delivery_route = stop.delivery_route
      if action == "create_order"
        sync_op.status = "applied"
        attribute_commercial_opportunity(payload, stop, action)
        return
      end

      sync_op.payload = closure
      apply_close_stop(sync_op, closure, client_time)
      raise OpportunityRejected, sync_op.error_message || "No se pudo registrar la venta." unless sync_op.status == "applied"
      attribute_commercial_opportunity(payload, stop, action)
    end

    def attribute_commercial_opportunity(payload, stop, action)
      return unless @company.commercial_suggestions_enabled?

      item = @company.commercial_opportunities.find_by(id: payload["commercial_opportunity_id"], customer_id: stop.customer_id)
      return unless item&.status.in?(%w[pending contacted]) && item.source_signature == payload["commercial_source_signature"]

      item.update!(status: "converted", result_stop: stop, result_action: action,
        handled_by: @user, handled_at: Time.current)
    end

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
        sync_op.error_message = "El recorrido todavía no está disponible." if sync_op.status == "rejected"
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
        if @company.driver_operation_mode == "sale_only" && (
            (payload["payments"] || {}).values.any? { |value| nonzero_visit_only_value?(value) } ||
            %w[water_returned_20l water_returned_12l].any? { |key| nonzero_visit_only_value?(payload[key]) } ||
            Array(payload["container_returns"]).any? { |item| nonzero_visit_only_value?(item["quantity"]) })
          sync_op.status = "rejected"
          sync_op.error_message = "La empresa solo registra ventas en las visitas. Actualizá la jornada."
          return
        end
        apply_water_visit(sync_op, stop, route, payload, client_time, new_status, rescheduled_date)
        sync_op.payload = payload.merge("result_visit_version" => stop.reload.updated_at.iso8601(6)) if sync_op.status == "applied"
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
      return unless check_route_load(sync_op, stop, payload)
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
        catalog_only_mode_override: stop.catalog_only?,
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
          next if line.product.historical_key.present? && !stop.catalog_only?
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
