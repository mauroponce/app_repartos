module Admin
  class DeliveryRoutesController < BaseController
    before_action :set_route, only: %i[update destroy optimize publish reassign]
    before_action :ensure_editable, only: %i[update destroy optimize publish reassign]

    def create
      date = parse_scheduled_date(params[:scheduled_date] || params.dig(:delivery_route, :scheduled_date))
      driver = current_company.drivers.find_by(id: params.dig(:delivery_route, :driver_id))

      if driver
        existing = current_company.delivery_routes.for_date(date).where(driver_id: driver.id, status: %w[draft published]).order(:id).first
        if existing
          redirect_to admin_planning_path(date: date, route_id: existing.id)
          return
        end
      end

      vehicle = current_company.vehicles.find_by(id: params.dig(:delivery_route, :vehicle_id)) ||
                (current_company.use_vehicles? && driver&.usual_vehicle&.status == "active" ? driver.usual_vehicle : nil)

      route = current_company.delivery_routes.create!(
        scheduled_date: date,
        driver: driver,
        vehicle: vehicle,
        name: params.dig(:delivery_route, :name).presence,
        departure_time: params.dig(:delivery_route, :departure_time).presence || current_company.default_departure_time,
        origin_type: current_company.depot_coordinates ? "depot" : "first_stop",
        return_to_depot: current_company.depot_coordinates.present? && current_company.return_to_depot?
      )

      redirect_to admin_planning_path(date: date, route_id: route.id), notice: "Ruta borrador creada."
    rescue ActiveRecord::RecordInvalid => e
      redirect_to admin_planning_path(date: date), alert: e.record.errors.full_messages.to_sentence
    end

    def update
      if @route.update(route_params)
        target_route = @route
        if @route.driver_id.present?
          Planning::ConsolidateDriverRoutes.new(company: current_company, scheduled_date: @route.scheduled_date).call
          target_route = current_company.delivery_routes.find_by(id: @route.id) ||
                         current_company.delivery_routes.for_date(@route.scheduled_date).where(driver_id: @route.driver_id).active.first
        end
        target_route&.recalculate_estimates!
        redirect_to admin_planning_path(date: @route.scheduled_date, route_id: target_route&.id), notice: "Ruta actualizada."
      else
        redirect_to admin_planning_path(date: @route.scheduled_date, route_id: @route.id),
          alert: @route.errors.full_messages.to_sentence
      end
    end

    def optimize
      Routing::RouteEstimator.new(@route).call(optimize: true)
      redirect_to admin_planning_path(date: @route.scheduled_date, route_id: @route.id),
        notice: "Secuencia optimizada (Haversine AMBA + ventanas + 2-opt)."
    end

    def publish
      if @route.driver.blank?
        redirect_to admin_planning_path(date: @route.scheduled_date, route_id: @route.id),
          alert: "Asigná un repartidor antes de publicar la ruta."
        return
      end
      if @route.stops.empty?
        redirect_to admin_planning_path(date: @route.scheduled_date, route_id: @route.id),
          alert: "Agregá al menos una parada antes de publicar."
        return
      end

      @route.recalculate_estimates!
      @route.update!(status: "published", published_at: Time.current)
      redirect_to admin_planning_path(date: @route.scheduled_date, route_id: @route.id),
        notice: "Ruta publicada. Ya está disponible en la app de #{@route.driver.name}."
    end

    def reassign
      new_driver = current_company.drivers.find_by(id: params[:driver_id])
      new_vehicle = params.key?(:vehicle_id) ? current_company.vehicles.find_by(id: params[:vehicle_id]) : :keep
      Planning::ReassignDriver.new(delivery_route: @route, new_driver: new_driver, new_vehicle: new_vehicle).call
      redirect_to admin_planning_path(date: @route.scheduled_date, route_id: @route.id),
        notice: "Asignación actualizada."
    end

    def destroy
      if @route.stops.any?(&:closed?)
        redirect_to admin_planning_path(date: @route.scheduled_date, route_id: @route.id),
          alert: "No se puede eliminar una ruta que ya tiene paradas cerradas."
        return
      end

      date = @route.scheduled_date
      ActiveRecord::Base.transaction do
        @route.stops.update_all(delivery_route_id: nil, position: 0, estimated_arrival_time: nil, out_of_window: false)
        @route.destroy!
      end
      redirect_to admin_planning_path(date: date), notice: "Ruta eliminada. Sus paradas volvieron a pendientes."
    end

    private

    def set_route
      @route = current_company.delivery_routes.find(params[:id])
    end

    def ensure_editable
      return if @route.editable?

      redirect_to admin_planning_path(date: @route.scheduled_date, route_id: @route.id),
        alert: "La ruta está #{DeliveryRoute::STATUS_LABELS[@route.status].downcase} y no se puede modificar."
    end

    def route_params
      params.require(:delivery_route).permit(:name, :driver_id, :vehicle_id, :departure_time, :origin_type, :return_to_depot)
    end
  end
end
