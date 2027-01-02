module Admin
  class StopResolutionsController < BaseController
    before_action :set_stop, only: %i[new create]

    def new
      return head :not_found unless @stop.status == "pending" && @stop.scheduled_date < operational_today

      @next_date = Planning::ResolvePastStops.next_delivery_date(@stop, from: operational_today + 1.day)
      @target_date = parse_target_date(params[:target_date]) || operational_today
      @drivers = current_company.active_drivers.order(:name).select do |driver|
        driver.works_on?(@target_date) && !driver.absent_on?(@target_date)
      end
      @suggested_driver = @stop.delivery_route&.driver if @drivers.include?(@stop.delivery_route&.driver)
      @existing_stops = current_company.stops.for_date(@target_date).where(customer_id: @stop.customer_id)
        .where.not(status: "skipped").includes(:delivery_route).order(:id)
      @scheduled_occurrence = current_company.customer_schedules.active.where(customer_id: @stop.customer_id)
        .any? { |schedule| schedule.occurs_on?(@target_date) }
      render layout: !turbo_frame_request?
    end

    def create
      result = resolve(Array(@stop.id))
      if result.success?
        redirect_to admin_planning_path(date: @stop.scheduled_date, visit_status: result.processed.first.status),
          status: :see_other, notice: "Visita resuelta: #{result.processed.first.status == 'skipped' ? 'omitida' : 'reprogramada'}."
      else
        redirect_to resolve_past_admin_stop_path(@stop, target_date: params[:target_date]),
          status: :see_other, alert: result.error
      end
    end

    def preview
      @kind = params[:kind].to_s
      @target_date = parse_target_date(params[:target_date])
      @reason = params[:reason].to_s
      ids = Array(params[:stop_ids]).map(&:to_i).uniq
      @stops = current_company.stops.where(id: ids, status: "pending")
        .where("scheduled_date < ?", operational_today)
        .includes(:delivery_route, :customer, :stop_product_lines)
        .order(:scheduled_date, :id).to_a
      @missing_count = ids.size - @stops.size
      @issues = {}
      duplicate_customers = @stops.group_by(&:customer_id).select { |_, stops| stops.many? }.keys
      @stops.each do |stop|
        issue = if !%w[rescheduled skipped].include?(@kind)
          "Elegí una acción válida."
        elsif duplicate_customers.include?(stop.customer_id) && @kind == "rescheduled"
          "Hay varias visitas del mismo cliente; resolvelas individualmente."
        elsif @kind == "rescheduled" && (!@target_date || @target_date < operational_today)
          "Elegí una fecha válida desde hoy."
        elsif @kind == "skipped" && @reason.blank?
          "Indicá un motivo."
        elsif @kind == "rescheduled" && !stop.customer.active?
          "Cliente inactivo."
        elsif @kind == "rescheduled" && (stop.customer.street.blank? || stop.customer.locality.nil?)
          "Domicilio no disponible."
        elsif @kind == "rescheduled" && stop.address_snapshot.present? && stop.address_snapshot != stop.customer.full_address
          "El domicilio cambió; revisá esta visita."
        elsif @kind == "rescheduled" && current_company.stops.for_date(@target_date).where(customer_id: stop.customer_id).where.not(status: "skipped").exists?
          "Ya existe una visita para ese cliente; vinculala individualmente."
        elsif @kind == "rescheduled" && current_company.customer_schedules.active.where(customer_id: stop.customer_id).any? { |schedule| schedule.occurs_on?(@target_date) }
          "Ese día corresponde una visita recurrente; vinculala individualmente."
        end
        @issues[stop.id] = issue if issue
      end
      @ready = @stops.reject { |stop| @issues.key?(stop.id) }
      render :preview, layout: !turbo_frame_request?
    end

    def bulk_create
      result = resolve(Array(params[:stop_ids]))
      if result.success?
        redirect_to admin_planning_path(history: "pending"), status: :see_other,
          notice: "Se resolvieron #{result.processed.size} visitas."
      else
        redirect_to admin_planning_path(history: "pending"), status: :see_other,
          alert: "No se resolvió ninguna visita: #{result.error}"
      end
    end

    private

    def set_stop
      @stop = current_company.stops.find(params[:id])
    end

    def operational_today
      Time.current.in_time_zone(current_company.time_zone).to_date
    end

    def parse_target_date(raw)
      Date.iso8601(raw.to_s) if raw.present?
    rescue ArgumentError
      nil
    end

    def resolve(ids)
      Planning::ResolvePastStops.new(company: current_company, actor: current_user, stop_ids: ids,
        kind: params[:kind], target_date: params[:target_date], target_driver_id: params[:target_driver_id],
        link_existing_stop_id: params[:link_existing_stop_id], reason: params[:reason]).call
    end
  end
end
