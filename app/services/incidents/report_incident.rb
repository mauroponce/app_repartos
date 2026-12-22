module Incidents
  class ReportIncident
    InvalidTransition = Class.new(StandardError)
    Result = Struct.new(:incident, :error, keyword_init: true) do
      def success?
        incident.present? && error.blank?
      end
    end

    CAUSE_CODE_TO_STOP_REASON = {
      "absent" => "absent",
      "closed" => "closed",
      "reject" => "rejected",
      "address" => "address_not_found"
    }.freeze

    def initialize(company:, actor:, params:, broadcast: true)
      @company = company
      @actor = actor
      @params = params.to_h.symbolize_keys
      @broadcast = broadcast
    end

    def call
      route = @company.delivery_routes.active.find_by(id: @params[:delivery_route_id])
      return Result.new(error: "Seleccioná una hoja de ruta válida.") unless route

      stop = if @params[:stop_id].present?
        route.stops.where.not(status: "skipped").find_by(id: @params[:stop_id])
      end
      if @params[:stop_id].present? && stop.nil?
        return Result.new(error: "La parada elegida no pertenece a la ruta seleccionada.")
      end

      outcome = if stop.nil?
        "route_issue"
      else
        requested = @params[:outcome].to_s
        %w[not_delivered partial pending_visit].include?(requested) ? requested : "not_delivered"
      end

      cause = @company.incident_causes.active.find_by(id: @params[:incident_cause_id])
      return Result.new(error: "Elegí una causa activa.") unless cause

      unless valid_cause_for_outcome?(cause, outcome)
        return Result.new(error: "La causa elegida no corresponde al tipo de incidencia seleccionado.")
      end

      notes = @params[:notes].to_s.strip
      if cause.requires_notes? && notes.blank?
        return Result.new(error: "La causa «#{cause.name}» requiere un comentario obligatorio.")
      end

      delivered_pkgs = parse_optional_int(@params[:delivered_packages_count])
      pending_pkgs = parse_optional_int(@params[:pending_packages_count])
      pending_summary = @params[:pending_merchandise_summary].to_s.strip.presence

      if outcome == "partial"
        if (pending_pkgs.nil? || pending_pkgs <= 0) && pending_summary.blank?
          return Result.new(error: "Para una entrega parcial, indicá los bultos pendientes o qué mercadería faltó entregar.")
        end
      else
        delivered_pkgs = nil
        pending_pkgs = nil
        pending_summary = nil
      end

      collection = @params[:collected_amount].to_s.strip.presence
      collection = BigDecimal(collection) if collection
      if collection && (stop.nil? || !%w[not_delivered partial].include?(outcome))
        return Result.new(error: "Este resultado no admite una cobranza en la incidencia.")
      end
      if collection&.negative?
        return Result.new(error: "El importe cobrado no puede ser negativo.")
      end
      if collection&.positive? && @params[:payment_method].blank?
        return Result.new(error: "Elegí un medio de pago para el importe cobrado.")
      end
      if !collection&.positive? && @params[:payment_method].present?
        return Result.new(error: "El medio de pago requiere un importe cobrado positivo.")
      end
      exception_reason = @params[:collection_exception_reason].to_s.strip.presence
      if collection&.positive? && (stop.amount_to_collect.nil? || collection > stop.amount_to_collect) &&
          (!cast_bool(@params[:collection_exception_confirmed]) || exception_reason.blank?)
        return Result.new(error: "Confirmá el cobro superior o no previsto e indicá un motivo.")
      end

      vehicle_blocked = outcome == "route_issue" && cast_bool(@params[:vehicle_blocked])
      urgent = cast_bool(@params[:urgent]) || cause.default_urgent? || vehicle_blocked
      reported_at = Time.current

      incident = nil

      ActiveRecord::Base.transaction do
        if @params[:operation_id].present?
          existing = @company.incidents.find_by(operation_id: @params[:operation_id])
          return Result.new(incident: existing) if existing
        end
        if stop.present?
          stop.lock!
          if %w[not_delivered partial].include?(outcome) && stop.status != "pending"
            raise InvalidTransition, "La visita ya tiene un cierre. Usá una corrección administrativa y conciliá cualquier reintento antes de cambiarlo."
          end
        end
        incident = @company.incidents.new(
          delivery_route: route,
          stop: stop,
          incident_cause: cause,
          reported_by: @actor,
          reported_by_name: @actor.name,
          reported_by_role: @actor.role,
          driver: route.driver,
          driver_name: route.driver&.name || "Sin repartidor",
          driver_color: route.driver_color,
          vehicle: route.vehicle,
          vehicle_label: route.vehicle&.display_name,
          scheduled_date: route.scheduled_date,
          category: cause.category,
          cause_name: cause.name,
          outcome: outcome,
          status: "open",
          urgent: urgent,
          vehicle_blocked: vehicle_blocked,
          notes: notes.presence,
          delivered_packages_count: delivered_pkgs,
          pending_packages_count: pending_pkgs,
          pending_merchandise_summary: pending_summary,
          latitude: @params[:latitude].presence,
          longitude: @params[:longitude].presence,
          operation_id: @params[:operation_id].presence,
          reported_at: reported_at
        )

        if @params[:photo].present?
          incident.photo.attach(@params[:photo])
        end

        unless incident.save
          raise ActiveRecord::Rollback
        end

        incident.incident_events.create!(
          company: @company,
          actor: @actor,
          actor_name: @actor.name,
          kind: "reported",
          description: build_initial_event_description(incident),
          occurred_at: reported_at
        )

        apply_stop_effect!(stop, route, incident, reported_at, collection, exception_reason) if stop.present?

        route.record_event!(
          kind: "incident_reported",
          description: "Incidencia ##{incident.id} (#{incident.cause_name})#{stop ? " en #{stop.customer.display_name}" : ' en ruta'}",
          actor: @actor,
          occurred_at: reported_at,
          metadata: { incident_id: incident.id, outcome: incident.outcome }
        )
      end

      if incident.nil? || !incident.persisted?
        return Result.new(error: incident&.errors&.full_messages&.to_sentence.presence || "No se pudo guardar la incidencia.")
      end

      DriverSync::BroadcastTrackingUpdate.new(delivery_route: route, stop: stop).call if @broadcast
      Result.new(incident: incident)
    rescue InvalidTransition => e
      Result.new(error: e.message)
    rescue ArgumentError
      Result.new(error: "Indicá un importe cobrado válido.")
    end

    private

    def valid_cause_for_outcome?(cause, outcome)
      case outcome
      when "route_issue" then cause.category == "route"
      when "partial" then cause.category == "goods"
      else %w[visit goods].include?(cause.category)
      end
    end

    def apply_stop_effect!(stop, route, incident, reported_at, collection, exception_reason)
      case incident.outcome
      when "not_delivered"
        if stop.status == "pending"
          stop.update!(
            status: "not_delivered",
            collected_amount: collection,
            payment_method: collection&.positive? ? @params[:payment_method].presence : nil,
            collection_exception_reason: exception_reason,
            failure_reason: CAUSE_CODE_TO_STOP_REASON[incident.incident_cause&.code] || "other",
            driver_notes: [ stop.driver_notes, incident.notes ].compact_blank.join(" · ").presence,
            completed_at: reported_at,
            closed_by: @actor
          )
          sync_route_progress!(route, reported_at)
        end
      when "partial"
        if stop.status != "delivered"
          summary_note = incident.pending_merchandise_summary.present? ? "Pendiente: #{incident.pending_merchandise_summary}" : nil
          stop.update!(
            status: "partially_delivered",
            collected_amount: collection,
            payment_method: collection&.positive? ? @params[:payment_method].presence : nil,
            collection_exception_reason: exception_reason,
            driver_notes: [ stop.driver_notes, incident.notes, summary_note ].compact_blank.join(" · ").presence,
            completed_at: stop.completed_at || reported_at,
            closed_by: stop.closed_by || @actor
          )
          sync_route_progress!(route, reported_at)
        end
      end
    end

    def sync_route_progress!(route, timestamp)
      if route.status == "published"
        route.update!(status: "in_progress", started_at: route.started_at || timestamp)
        route.record_event!(
          kind: "started",
          description: "Recorrido en curso a partir de registro operativo",
          actor: @actor,
          occurred_at: timestamp
        )
      end

      if route.status == "in_progress" && route.stops.where(status: "pending").none?
        route.update!(status: "completed", completed_at: timestamp)
        route.record_event!(
          kind: "completed",
          description: "Todas las paradas operativas de la ruta quedaron cerradas",
          actor: @actor,
          occurred_at: timestamp
        )
      end
    end

    def build_initial_event_description(incident)
      parts = [ "Reportó la incidencia (#{incident.outcome_label})" ]
      parts << "Repartidor en ruta: #{incident.driver_name}"
      parts << "Vehículo detenido" if incident.vehicle_blocked?
      parts.join(" · ")
    end

    def parse_optional_int(raw)
      return nil if raw.to_s.strip.blank?
      Integer(raw.to_s.strip, 10)
    rescue ArgumentError
      nil
    end

    def cast_bool(val)
      ActiveModel::Type::Boolean.new.cast(val) == true
    end
  end
end
