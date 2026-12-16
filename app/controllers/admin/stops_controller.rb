module Admin
  class StopsController < BaseController
    before_action :set_stop, only: %i[edit update destroy assign move skip restore]

    def new
      @date = parse_scheduled_date(params[:date])
      @stop = current_company.stops.new(
        scheduled_date: @date,
        delivery_route_id: params[:delivery_route_id],
        customer_id: params[:customer_id]
      )
      @customers = current_company.customers.active.includes(:locality).order(:name)
      @routes = current_company.delivery_routes.for_date(@date).active.includes(:driver)
      render layout: false if turbo_frame_request?
    end

    def create
      @stop = current_company.stops.new(stop_params)
      customer = scoped_customer(@stop.customer_id)
      route = scoped_delivery_route(@stop.delivery_route_id)

      if customer && params.dig(:stop, :time_window_mode).blank?
        day_schedule = @stop.scheduled_date ? customer.customer_schedules.active.find_by(weekday: @stop.scheduled_date.cwday) : nil
        source = day_schedule || customer
        @stop.time_window_mode = (day_schedule ? day_schedule.effective_time_window_mode : customer.time_window_mode).presence || "any"
        @stop.preferred_time ||= (day_schedule ? day_schedule.effective_preferred_time : source.preferred_time) if @stop.time_window_mode == "preferred"
        @stop.window_start ||= (day_schedule ? day_schedule.effective_window_start : source.window_start) if @stop.time_window_mode == "window"
        @stop.window_end ||= (day_schedule ? day_schedule.effective_window_end : source.window_end) if @stop.time_window_mode == "window"
      elsif @stop.time_window_mode.blank?
        @stop.time_window_mode = "any"
      end

      if route.present?
        @stop.position = (route.stops.maximum(:position) || 0) + 1
      end

      if save_with_scoped_associations(@stop, customer:, route:)
        route&.recalculate_estimates!
        redirect_to admin_planning_path(date: @stop.scheduled_date, route_id: @stop.delivery_route_id),
          notice: "Parada agregada."
      else
        @date = @stop.scheduled_date || Date.current
        @customers = current_company.customers.active.includes(:locality).order(:name)
        @routes = current_company.delivery_routes.for_date(@date).active.includes(:driver)
        render :new, status: :unprocessable_entity, layout: !turbo_frame_request?
      end
    end

    def edit
      @routes = current_company.delivery_routes.for_date(@stop.scheduled_date).active.includes(:driver)
      render layout: false if turbo_frame_request?
    end

    def update
      old_route = @stop.delivery_route
      @stop.assign_attributes(stop_params)
      customer = scoped_customer(@stop.customer_id)
      new_route = scoped_delivery_route(@stop.delivery_route_id)

      if new_route.present? && new_route != old_route
        @stop.position = (new_route.stops.maximum(:position) || 0) + 1
        @stop.status = "pending" if @stop.status == "skipped"
      end

      if save_with_scoped_associations(@stop, customer:, route: new_route)
        old_route&.recalculate_estimates!
        new_route&.recalculate_estimates! if new_route != old_route
        redirect_to admin_planning_path(date: @stop.scheduled_date, route_id: @stop.delivery_route_id),
          notice: "Parada actualizada."
      else
        @routes = current_company.delivery_routes.for_date(@stop.scheduled_date).active.includes(:driver)
        render :edit, status: :unprocessable_entity, layout: !turbo_frame_request?
      end
    end

    def assign
      old_route = @stop.delivery_route
      new_route = params[:delivery_route_id].present? ? current_company.delivery_routes.find(params[:delivery_route_id]) : nil

      new_pos = new_route ? (new_route.stops.maximum(:position) || 0) + 1 : 0
      @stop.update!(delivery_route: new_route, position: new_pos, status: "pending")

      old_route&.recalculate_estimates!
      new_route&.recalculate_estimates!

      redirect_to admin_planning_path(date: @stop.scheduled_date, route_id: new_route&.id || old_route&.id),
        notice: new_route ? "Parada asignada a #{new_route.display_name}." : "Parada quitada de la ruta."
    end

    def move
      route = @stop.delivery_route
      if route.present?
        ordered = route.stops.ordered.to_a
        idx = ordered.index(@stop)
        if idx
          target = params[:direction] == "up" ? idx - 1 : idx + 1
          if target.between?(0, ordered.size - 1)
            ordered[idx], ordered[target] = ordered[target], ordered[idx]
            ActiveRecord::Base.transaction do
              ordered.each_with_index { |s, i| s.update_column(:position, i + 1) }
            end
            route.recalculate_estimates!
          end
        end
      end

      redirect_to admin_planning_path(date: @stop.scheduled_date, route_id: route&.id)
    end

    def skip
      old_route = @stop.delivery_route
      @stop.update!(delivery_route: nil, position: 0, status: "skipped")
      old_route&.recalculate_estimates!
      redirect_to admin_planning_path(date: @stop.scheduled_date, route_id: old_route&.id),
        notice: "Visita omitida para esta fecha."
    end

    def restore
      @stop.update!(status: "pending")
      redirect_to admin_planning_path(date: @stop.scheduled_date), notice: "Visita recuperada a pendientes."
    end

    def destroy
      date = @stop.scheduled_date
      route = @stop.delivery_route
      if @stop.customer_schedule_id.present?
        @stop.update!(status: "skipped", delivery_route: nil, position: 0)
        notice_msg = "Visita omitida para esta fecha."
      else
        @stop.destroy!
        notice_msg = "Parada eliminada."
      end
      route&.recalculate_estimates!
      redirect_to admin_planning_path(date: date, route_id: route&.id), notice: notice_msg
    end

    private

    def set_stop
      @stop = current_company.stops.find(params[:id])
    end

    def scoped_customer(customer_id)
      return nil if customer_id.blank?

      current_company.customers.find_by(id: customer_id)
    end

    def scoped_delivery_route(route_id)
      return nil if route_id.blank?

      current_company.delivery_routes.find_by(id: route_id)
    end

    def save_with_scoped_associations(stop, customer:, route:)
      stop.valid?
      if stop.customer_id.present? && customer.nil? && stop.errors[:customer].blank?
        stop.errors.add(:customer, "debe pertenecer a la misma empresa")
      end
      if stop.delivery_route_id.present? && route.nil? && stop.errors[:delivery_route].blank?
        stop.errors.add(:delivery_route, "debe pertenecer a la misma empresa")
      end

      return false if stop.errors.any?

      stop.save!(validate: false)
      true
    end

    def stop_params
      params.require(:stop).permit(
        :scheduled_date, :delivery_route_id, :customer_id,
        :remito_number, :merchandise_summary, :packages_count, :weight_kg, :amount_to_collect, :notes,
        :time_window_mode, :preferred_time, :window_start, :window_end
      )
    end
  end
end
