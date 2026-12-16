module Admin
  class PlanningController < BaseController
    def show
      @date = parse_scheduled_date(params[:date])
      @view_mode = params[:mode] == "tracking" ? "tracking" : "plan"

      # Materializamos de forma idempotente las recurrencias activas de la fecha si hay horarios vigentes
      Planning::MaterializeDayStops.new(company: current_company, scheduled_date: @date).call

      @routes = current_company.delivery_routes
        .for_date(@date)
        .active
        .includes(:driver, :vehicle, stops: [ { customer: :locality }, :stop_evidences ])
        .order(:created_at, :id)

      @selected_route = if params[:route_id].present?
        @routes.find { |r| r.id == params[:route_id].to_i }
      else
        @routes.first
      end

      @unassigned_stops = current_company.stops
        .for_date(@date)
        .unassigned
        .includes(customer: [ :locality, :usual_driver ])
        .order(:id)

      @skipped_stops = current_company.stops
        .for_date(@date)
        .where(status: "skipped")
        .includes(customer: :locality)
        .order(:id)

      @drivers = current_company.active_drivers.includes(:usual_vehicle).to_a
      if @selected_route&.driver && @drivers.none? { |d| d.id == @selected_route.driver_id }
        @drivers << @selected_route.driver
      end

      @vehicles = current_company.vehicles.available.to_a
      if @selected_route&.vehicle && @vehicles.none? { |v| v.id == @selected_route.vehicle_id }
        @vehicles << @selected_route.vehicle
      end
      @absences = current_company.driver_absences.covering_date(@date).includes(:driver, :replacement_driver)
      @map_payload = build_map_payload
    end

    def materialize
      date = parse_scheduled_date(params[:date])
      count = Planning::MaterializeDayStops.new(company: current_company, scheduled_date: date).call
      redirect_to admin_planning_path(date: date), notice: count.positive? ? "Se cargaron #{count} paradas recurrentes." : "No había paradas recurrentes pendientes de cargar."
    end

    def auto_plan
      date = parse_scheduled_date(params[:date])
      Planning::MaterializeDayStops.new(company: current_company, scheduled_date: date).call
      routes = Routing::ClusterPlanner.new(company: current_company, scheduled_date: date).call

      if routes.any?
        redirect_to admin_planning_path(date: date, route_id: routes.first.id),
          notice: "Se planificaron #{routes.size} ruta(s) con heurística de zona + 2-opt."
      else
        redirect_to admin_planning_path(date: date),
          alert: "No se pudieron armar rutas automáticas. Verificá que haya paradas pendientes y repartidores activos disponibles."
      end
    end

    private

    def build_map_payload
      {
        center: current_company.map_center_coordinates,
        depot: current_company.depot_coordinates ? {
          lat: current_company.depot_latitude.to_f,
          lon: current_company.depot_longitude.to_f,
          label: "Depósito · #{current_company.name}"
        } : nil,
        selected_route_id: @selected_route&.id,
        routes: @routes.map do |route|
          {
            id: route.id,
            name: route.display_name,
            color: route.driver_color,
            status: route.status,
            origin_type: route.origin_type,
            return_to_depot: route.return_to_depot,
            stops: route.stops.map do |stop|
              next unless stop.customer.located?
              {
                id: stop.id,
                position: stop.position,
                name: stop.customer.name,
                address: stop.customer.full_address,
                status: stop.status,
                time_window: stop.effective_time_window_label,
                eta: stop.estimated_arrival_time,
                out_of_window: stop.out_of_window,
                lat: stop.customer.latitude.to_f,
                lon: stop.customer.longitude.to_f
              }
            end.compact
          }
        end,
        unassigned: @unassigned_stops.filter_map do |stop|
          next unless stop.customer.located?
          {
            id: stop.id,
            name: stop.customer.name,
            address: stop.customer.full_address,
            time_window: stop.effective_time_window_label,
            usual_driver: stop.customer.usual_driver&.name,
            lat: stop.customer.latitude.to_f,
            lon: stop.customer.longitude.to_f
          }
        end
      }
    end
  end
end
