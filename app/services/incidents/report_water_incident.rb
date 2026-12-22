module Incidents
  class ReportWaterIncident
    Result = Struct.new(:incident, :error, keyword_init: true) do
      def success? = incident.present? && error.blank?
    end

    def initialize(company:, actor:, params:)
      @company, @actor, @params = company, actor, params.to_h.symbolize_keys
    end

    def call
      return Result.new(error: "Este reporte sólo corresponde al perfil de agua.") unless @company.water_delivery?
      return Result.new(error: "Sólo administración de la empresa puede reportar incidencias.") unless @actor.admin? && @actor.company_id == @company.id

      route = @company.delivery_routes.where(status: %w[published in_progress completed]).find_by(id: @params[:delivery_route_id])
      return Result.new(error: "Elegí una ruta publicada válida.") unless route
      stop = route.stops.where(status: "pending").find_by(id: @params[:stop_id]) if @params[:stop_id].present?
      return Result.new(error: "Elegí una visita pendiente de esa ruta.") if @params[:stop_id].present? && stop.nil?
      cause = @company.incident_causes.active.find_by(id: @params[:incident_cause_id])
      return Result.new(error: "Elegí una causa activa.") unless cause
      if stop.nil? && cause.category != "route" || stop && cause.category == "route"
        return Result.new(error: "La causa no corresponde al lugar elegido.")
      end
      notes = @params[:notes].to_s.strip
      return Result.new(error: "Indicá una observación para esta causa.") if cause.requires_notes? && notes.blank?

      incident = nil
      ActiveRecord::Base.transaction do
        stop&.lock!
        if stop && stop.status != "pending"
          raise ActiveRecord::RecordInvalid.new(stop)
        end
        now = Time.current
        incident = @company.incidents.create!(delivery_route: route, stop: stop,
          incident_cause: cause, reported_by: @actor, reported_by_name: @actor.name,
          reported_by_role: @actor.role, driver: route.driver,
          driver_name: route.driver&.name || "Sin repartidor", driver_color: route.driver_color,
          vehicle: route.vehicle, vehicle_label: route.vehicle&.display_name,
          scheduled_date: route.scheduled_date, category: cause.category,
          cause_name: cause.name, outcome: stop ? "pending_visit" : "route_issue",
          status: "open", urgent: !!(cause.default_urgent? || ActiveModel::Type::Boolean.new.cast(@params[:urgent])),
          notes: notes.presence, reported_at: now)
        incident.photo.attach(@params[:photo]) if @params[:photo].present?
        incident.incident_events.create!(company: @company, actor: @actor,
          actor_name: @actor.name, kind: "reported",
          description: "Aviso operativo: #{cause.name}. #{notes}", occurred_at: now)
        route.record_event!(kind: "incident_reported", actor: @actor,
          description: "Incidencia ##{incident.id} en #{stop ? stop.customer.display_name : 'ruta'}",
          occurred_at: now, metadata: { incident_id: incident.id })
      end
      DriverSync::BroadcastTrackingUpdate.new(delivery_route: route, stop: stop).call
      Result.new(incident: incident)
    rescue ActiveRecord::RecordInvalid => e
      Result.new(error: e.record.errors.full_messages.to_sentence.presence || "La visita cambió; actualizá la pantalla.")
    end
  end
end
