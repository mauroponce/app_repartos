module Admin
  class IncidentsController < BaseController
    STATUS_TABS = {
      "all" => "Todas",
      "open" => "Pendientes",
      "in_progress" => "En gestión",
      "resolved" => "Resueltas",
      "dismissed" => "Descartadas"
    }.freeze

    PRIORITY_OPTIONS = {
      "all" => "Todas",
      "urgent" => "Urgentes",
      "normal" => "Normales"
    }.freeze

    before_action :set_incident, only: %i[show take decision decide reschedule_form reschedule]

    def index
      IncidentCause.seed_defaults_for!(current_company)

      @status_filter = params[:status].presence_in(STATUS_TABS.keys) || "all"
      @q = params[:q].to_s.strip
      @driver_id = params[:driver_id].presence
      @priority = params[:priority].presence_in(PRIORITY_OPTIONS.keys) || "all"
      @date_filter = parse_optional_date(params[:date])
      @date_param = @date_filter&.iso8601
      @filters_active = @q.present? || @driver_id.present? || @priority != "all" || @date_filter.present?

      @drivers = current_company.drivers.order(:name)

      filtered_base = build_filtered_scope
      grouped_counts = filtered_base.group("incidents.status").count
      @tab_counts = {
        "all" => grouped_counts.values.sum,
        "open" => grouped_counts["open"].to_i,
        "in_progress" => grouped_counts["in_progress"].to_i,
        "resolved" => grouped_counts["resolved"].to_i,
        "dismissed" => grouped_counts["dismissed"].to_i
      }

      list_scope = @status_filter == "all" ? filtered_base : filtered_base.where(incidents: { status: @status_filter })
      @incidents = list_scope
        .includes(:delivery_route, :incident_cause, stop: { customer: :locality })
        .prioritized
        .limit(150)
        .to_a

      @urgent_open_count = @incidents.count { |inc| inc.active_case? && inc.urgent? }

      if params[:open_id].present?
        @open_incident = current_company.incidents.find_by(id: params[:open_id])
      end
    end

    def show
      render layout: !turbo_frame_request?
    end

    def new
      IncidentCause.seed_defaults_for!(current_company)
      prepare_new_form
      return render :water_new, layout: !turbo_frame_request? if current_company.water_delivery?
      render layout: !turbo_frame_request?
    end

    def create
      IncidentCause.seed_defaults_for!(current_company)
      if current_company.water_delivery? && params.fetch(:incident, {}).keys.any? { |key| %w[outcome vehicle_blocked collected_amount payment_method delivered_packages_count pending_packages_count pending_merchandise_summary].include?(key) }
        return head :unprocessable_entity
      end
      service = current_company.water_delivery? ? Incidents::ReportWaterIncident : Incidents::ReportIncident
      result = service.new(
        company: current_company,
        actor: current_user,
        params: current_company.water_delivery? ? water_incident_params : incident_params
      ).call

      if result.success?
        target = if params[:return_to] == "tracking"
          admin_tracking_path(date: result.incident.scheduled_date)
        else
          admin_incidents_path(open_id: result.incident.id)
        end
        redirect_to target, notice: "Incidencia ##{result.incident.id} registrada."
      else
        @error_message = result.error
        prepare_new_form(from_params: current_company.water_delivery? ? water_incident_params : incident_params)
        render(current_company.water_delivery? ? :water_new : :new, status: :unprocessable_entity, layout: !turbo_frame_request?)
      end
    end

    def take
      if @incident.status == "open"
        ActiveRecord::Base.transaction do
          @incident.update!(status: "in_progress")
          @incident.incident_events.create!(
            company: current_company,
            actor: current_user,
            actor_name: current_user.name,
            kind: "taken",
            description: "Tomó el caso.",
            occurred_at: Time.current
          )
        end
      end

      redirect_to admin_incidents_path(open_id: @incident.id), notice: "Caso ##{@incident.id} en gestión."
    end

    def decision
      @decision_kind = params[:kind].presence_in(%w[note resolved dismissed]) || "note"
      render layout: !turbo_frame_request?
    end

    def decide
      @decision_kind = params[:kind].presence_in(%w[note resolved dismissed]) || "note"
      note = params[:notes].to_s.strip

      if note.blank?
        @error_message = "Escribí un comentario para registrar esta acción."
        render :decision, status: :unprocessable_entity, layout: !turbo_frame_request?
        return
      end

      if @decision_kind != "note" && !@incident.active_case?
        redirect_to admin_incidents_path(open_id: @incident.id), alert: "El caso ya se encontraba cerrado."
        return
      end

      now = Time.current
      ActiveRecord::Base.transaction do
        if @decision_kind == "note"
          @incident.incident_events.create!(
            company: current_company,
            actor: current_user,
            actor_name: current_user.name,
            kind: "note",
            description: note,
            occurred_at: now
          )
        else
          @incident.update!(status: @decision_kind, resolved_at: now)
          label = Incident::STATUS_LABELS[@decision_kind]
          @incident.incident_events.create!(
            company: current_company,
            actor: current_user,
            actor_name: current_user.name,
            kind: @decision_kind,
            description: "#{label} · #{note}",
            occurred_at: now
          )
        end
      end

      if @decision_kind == "note"
        redirect_to admin_incidents_path(open_id: @incident.id), notice: "Nota agregada al caso ##{@incident.id}."
      else
        redirect_to admin_incidents_path, notice: "Incidencia ##{@incident.id} #{Incident::STATUS_LABELS[@decision_kind].downcase}."
      end
    end

    def reschedule_form
      unless @incident.can_reschedule?
        redirect_to admin_incidents_path(open_id: @incident.id), alert: "Esta incidencia no admite reprogramación."
        return
      end

      @drivers = current_company.active_drivers.includes(:usual_vehicle)
      @default_date = [ Date.current, @incident.scheduled_date ].max + 1.day
      render layout: !turbo_frame_request?
    end

    def reschedule
      result = Incidents::RescheduleStop.new(
        incident: @incident,
        actor: current_user,
        target_date: params[:target_date],
        target_driver_id: params[:target_driver_id],
        notes: params[:notes],
        delivery_ids: params[:delivery_ids],
        pending_amount_to_collect: params[:pending_amount_to_collect],
        amount_adjustment_reason: params[:amount_adjustment_reason]
      ).call

      if result.success?
        redirect_to admin_incidents_path(open_id: @incident.id),
          notice: "Reintento programado para el #{result.stop.scheduled_date.strftime('%d/%m/%Y')}."
      else
        @error_message = result.error
        @drivers = current_company.active_drivers.includes(:usual_vehicle)
        @default_date = parse_optional_date(params[:target_date]) || (@incident.scheduled_date + 1.day)
        render :reschedule_form, status: :unprocessable_entity, layout: !turbo_frame_request?
      end
    end

    private

    def set_incident
      @incident = current_company.incidents
        .includes(
          :delivery_route,
          :driver,
          :vehicle,
          :incident_cause,
          { rescheduled_stop: { delivery_route: :driver } },
          { stop: { customer: :locality } },
          { incident_events: :actor },
          { photo_attachment: :blob }
        )
        .find(params[:id])
    end

    def build_filtered_scope
      scope = current_company.incidents.left_joins(stop: :customer)
      scope = scope.where(driver_id: @driver_id.to_i) if @driver_id.present?
      scope = scope.where(urgent: @priority == "urgent") if %w[urgent normal].include?(@priority)
      scope = scope.where(scheduled_date: @date_filter) if @date_filter.present?

      if @q.present?
        clean_num = @q.delete_prefix("#")
        pattern = "%#{ActiveRecord::Base.sanitize_sql_like(@q)}%"
        if clean_num.match?(/\A\d+\z/)
          scope = scope.where(
            "incidents.id = :exact_id OR incidents.cause_name ILIKE :pat OR incidents.driver_name ILIKE :pat OR incidents.reported_by_name ILIKE :pat OR incidents.vehicle_label ILIKE :pat OR customers.name ILIKE :pat",
            exact_id: clean_num.to_i,
            pat: pattern
          )
        else
          scope = scope.where(
            "incidents.cause_name ILIKE :pat OR incidents.driver_name ILIKE :pat OR incidents.reported_by_name ILIKE :pat OR incidents.vehicle_label ILIKE :pat OR customers.name ILIKE :pat",
            pat: pattern
          )
        end
      end

      scope
    end

    def prepare_new_form(from_params: {})
      requested_route = if (rid = from_params[:delivery_route_id].presence || params[:delivery_route_id].presence)
        current_company.delivery_routes.active.find_by(id: rid)
      end

      @date = if requested_route
        requested_route.scheduled_date
      elsif params[:date].present?
        parse_scheduled_date(params[:date])
      else
        Date.current
      end

      @routes = current_company.delivery_routes
        .for_date(@date)
        .where(status: %w[published in_progress completed])
        .includes(:driver, :vehicle, stops: { customer: :locality })
        .order(:departure_time, :id)
        .to_a

      if @routes.empty? && params[:date].blank? && requested_route.nil?
        latest_date = current_company.delivery_routes
          .where(status: %w[published in_progress completed])
          .maximum(:scheduled_date)
        if latest_date.present?
          @date = latest_date
          @routes = current_company.delivery_routes
            .for_date(@date)
            .where(status: %w[published in_progress completed])
            .includes(:driver, :vehicle, stops: { customer: :locality })
            .order(:departure_time, :id)
            .to_a
        end
      end

      @selected_route = requested_route || @routes.first
      @selected_stop_id = (from_params[:stop_id].presence || params[:stop_id].presence)&.to_i
      @selected_outcome = from_params[:outcome].presence || (@selected_stop_id ? "not_delivered" : "route_issue")
      @selected_cause_id = from_params[:incident_cause_id].presence&.to_i
      @notes_val = from_params[:notes].to_s
      @urgent_val = ActiveModel::Type::Boolean.new.cast(from_params[:urgent])
      @vehicle_blocked_val = ActiveModel::Type::Boolean.new.cast(from_params[:vehicle_blocked])
      @delivered_pkgs_val = from_params[:delivered_packages_count]
      @pending_pkgs_val = from_params[:pending_packages_count]
      @pending_summary_val = from_params[:pending_merchandise_summary]
      @return_to = params[:return_to].presence

      @causes = current_company.incident_causes.active.ordered.to_a
    end

    def incident_params
      params.require(:incident).permit(
        :delivery_route_id,
        :stop_id,
        :outcome,
        :incident_cause_id,
        :notes,
        :urgent,
        :vehicle_blocked,
        :delivered_packages_count,
        :pending_packages_count,
        :pending_merchandise_summary,
        :collected_amount,
        :payment_method,
        :collection_exception_confirmed,
        :collection_exception_reason,
        :photo
      )
    end

    def water_incident_params
      params.require(:incident).permit(:delivery_route_id, :stop_id, :incident_cause_id, :notes, :urgent, :photo)
    end

    def parse_optional_date(raw)
      return nil if raw.blank?
      Date.parse(raw.to_s)
    rescue ArgumentError
      nil
    end
  end
end
