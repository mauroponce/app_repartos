module Admin
  class DeliveryRoutesController < BaseController
    before_action :set_route, only: %i[update destroy optimize publish reassign events]
    before_action :ensure_editable, only: %i[update destroy optimize publish reassign]

    def create
      date = parse_scheduled_date(params[:scheduled_date] || params.dig(:delivery_route, :scheduled_date))
      driver = current_company.drivers.find_by(id: params.dig(:delivery_route, :driver_id))

      create_route = lambda do
        if driver
          scope = current_company.delivery_routes.for_date(date).where(driver_id: driver.id)
          scope = current_company.water_delivery? ? scope.active : scope.where(status: %w[draft published])
          existing = scope.order(:id).first
          next [ existing, false ] if existing
        end

        vehicle = current_company.vehicles.find_by(id: params.dig(:delivery_route, :vehicle_id)) ||
                  (current_company.use_vehicles? && driver&.usual_vehicle&.status == "active" ? driver.usual_vehicle : nil)
        route = current_company.delivery_routes.create!(scheduled_date: date, driver: driver, vehicle: vehicle,
          name: params.dig(:delivery_route, :name).presence,
          departure_time: params.dig(:delivery_route, :departure_time).presence || current_company.default_departure_time,
          origin_type: current_company.depot_coordinates ? "depot" : "first_stop",
          return_to_depot: current_company.depot_coordinates.present? && current_company.return_to_depot?)
        route.record_event!(kind: "created",
          description: "Ruta borrador creada#{driver ? " para #{driver.name}" : ''}#{vehicle ? " · #{vehicle.display_name}" : ''}", actor: current_user)
        [ route, true ]
      end
      route, created = current_company.water_delivery? ? current_company.with_lock(&create_route) : create_route.call
      redirect_to admin_planning_path(date: date, route_id: route.id), notice: ("Ruta borrador creada." if created)
    rescue ActiveRecord::RecordInvalid => e
      redirect_to admin_planning_path(date: date), alert: e.record.errors.full_messages.to_sentence
    end

    def update
      ActiveRecord::Base.transaction do
        current_company.lock! if current_company.water_delivery?
        return reject_changed_route unless lock_route_and_stops! && @route.editable?
        if @route.stops.any?(&:closed?) && route_params[:driver_id].present? && route_params[:driver_id].to_i != @route.driver_id
          redirect_to admin_planning_path(date: @route.scheduled_date, route_id: @route.id),
            alert: "La ruta tiene entregas cerradas. Reasigná sólo las pendientes."
          return
        end
        if current_company.water_delivery? && route_params[:driver_id].present? && route_params[:driver_id].to_i != @route.driver_id
          others = current_company.delivery_routes.for_date(@route.scheduled_date).active.where(driver_id: route_params[:driver_id]).where.not(id: @route.id).includes(:stops)
          if others.any? { |route| !route.editable? || route.stops.any?(&:closed?) }
            redirect_to admin_planning_path(date: @route.scheduled_date, route_id: @route.id),
              alert: "El repartidor ya tiene una ruta en curso, finalizada o con visitas cerradas."
            return
          end
        end
        old_driver_id = @route.driver_id
        old_driver_name = @route.driver&.name || "Sin repartidor"
        old_vehicle_id = @route.vehicle_id
        old_vehicle_name = @route.vehicle&.display_name || "Sin vehículo"

        if @route.update(route_params)
          target_route = @route
          if @route.driver_id.present?
            Planning::ConsolidateDriverRoutes.new(company: current_company, scheduled_date: @route.scheduled_date).call
            target_route = current_company.delivery_routes.find_by(id: @route.id) ||
                           current_company.delivery_routes.for_date(@route.scheduled_date).where(driver_id: @route.driver_id).active.first
          end
          if target_route.present?
            if old_driver_id != target_route.driver_id
              target_route.record_event!(
                kind: "driver_changed",
                description: "Repartidor cambiado de #{old_driver_name} a #{target_route.driver&.name || 'Sin repartidor'}",
                actor: current_user,
                metadata: { previous_driver_name: old_driver_name, new_driver_name: target_route.driver&.name }
              )
            end
            if old_vehicle_id != target_route.vehicle_id
              target_route.record_event!(
                kind: "vehicle_changed",
                description: "Vehículo cambiado de #{old_vehicle_name} a #{target_route.vehicle&.display_name || 'Sin vehículo'}",
                actor: current_user,
                metadata: { previous_vehicle_label: old_vehicle_name, new_vehicle_label: target_route.vehicle&.display_name }
              )
            end
            target_route.recalculate_estimates!
            DriverSync::BroadcastTrackingUpdate.after_commit(delivery_route: target_route)
          end
          redirect_to admin_planning_path(date: @route.scheduled_date, route_id: target_route&.id), notice: "Ruta actualizada."
        else
          redirect_to admin_planning_path(date: @route.scheduled_date, route_id: @route.id),
            alert: @route.errors.full_messages.to_sentence
        end
      end
    end

    def optimize
      ActiveRecord::Base.transaction do
        return reject_changed_route unless lock_route_and_stops! && @route.editable?
        Routing::RouteEstimator.new(@route).call(optimize: true)
      end
      notice = "Secuencia optimizada (Haversine AMBA + ventanas + 2-opt)."
      if current_company.water_delivery? && @route.stops.where.not(status: "skipped").includes(:customer).any? { |stop| !stop.customer.located? }
        notice += " Las visitas sin coordenadas conservan su posición; las distancias y horarios son aproximados."
      end
      redirect_to admin_planning_path(date: @route.scheduled_date, route_id: @route.id), notice: notice
    end

    def publish
      problems = []
      current_company.with_lock do
        @route.reload
        problems = @route.publication_errors
        if problems.empty?
          @route.recalculate_estimates!
          @route.update!(status: "published", published_at: Time.current)
          @route.record_event!(
            kind: "published",
            description: "Ruta publicada para #{@route.driver.name}#{@route.vehicle ? " · #{@route.vehicle.display_name}" : ''}",
            actor: current_user
          )
        end
      end
      if problems.any?
        redirect_to admin_planning_path(date: @route.scheduled_date, route_id: @route.id), alert: problems.join(". ")
        return
      end
      redirect_to admin_planning_path(date: @route.scheduled_date, route_id: @route.id),
        notice: "Ruta publicada. Ya está disponible en la app de #{@route.driver.name}."
    end

    def reassign
      ActiveRecord::Base.transaction do
        current_company.lock! if current_company.water_delivery?
        return reject_changed_route unless lock_route_and_stops! && @route.editable?
        new_driver = current_company.drivers.find_by(id: params[:driver_id])
        if @route.stops.any?(&:closed?) && new_driver&.id != @route.driver_id
          redirect_to admin_planning_path(date: @route.scheduled_date, route_id: @route.id),
            alert: "La ruta tiene entregas cerradas. Reasigná sólo las pendientes."
          return
        end
        new_vehicle = params.key?(:vehicle_id) ? current_company.vehicles.find_by(id: params[:vehicle_id]) : :keep
        target_route = Planning::ReassignDriver.new(delivery_route: @route, new_driver: new_driver, new_vehicle: new_vehicle, actor: current_user).call
        DriverSync::BroadcastTrackingUpdate.after_commit(delivery_route: target_route)
        redirect_to admin_planning_path(date: @route.scheduled_date, route_id: @route.id),
          notice: "Asignación actualizada."
      end
    rescue ArgumentError => e
      redirect_to admin_planning_path(date: @route.scheduled_date, route_id: @route.id), alert: e.message
    end

    def events
      @events = @route.delivery_route_events.includes(:actor, :driver).to_a
      @incidents = @route.incidents.includes(stop: :customer).to_a
      render layout: !turbo_frame_request?
    end

    def destroy
      date = @route.scheduled_date
      ActiveRecord::Base.transaction do
        current_company.lock! if current_company.water_delivery?
        return reject_changed_route unless lock_route_and_stops! && @route.editable?
        if @route.stops.any?(&:closed?)
          redirect_to admin_planning_path(date: @route.scheduled_date, route_id: @route.id),
            alert: "No se puede eliminar una ruta que ya tiene paradas cerradas."
          return
        end

        @route.stops.update_all(delivery_route_id: nil, position: 0, estimated_arrival_time: nil, out_of_window: false)
        @route.destroy!
      end
      redirect_to admin_planning_path(date: date), notice: "Ruta eliminada. Sus paradas volvieron a pendientes."
    end

    private

    def lock_route_and_stops!
      stop_ids = @route.stops.order(:id).pluck(:id)
      @route.stops.where(id: stop_ids).order(:id).each(&:lock!)
      @route.lock!
      @route.stops.order(:id).pluck(:id) == stop_ids
    end

    def reject_changed_route
      redirect_to admin_planning_path(date: @route.scheduled_date, route_id: @route.id),
        alert: "La ruta cambió de estado; actualizá la planificación."
    end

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
