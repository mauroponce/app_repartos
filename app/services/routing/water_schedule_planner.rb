module Routing
  # Las paradas nuevas se agregan al final de los borradores ya preparados.
  class WaterSchedulePlanner
    def initialize(company:, scheduled_date:, stops: nil)
      @company, @date, @targets = company, scheduled_date, stops
    end

    def call
      @company.with_lock do
        stops = @company.stops.for_date(@date).where(delivery_route_id: nil, status: "pending")
          .where("water_schedule_snapshot = ? OR customer_schedule_id IS NULL", true)
        stops = stops.where(id: Array(@targets).map(&:id)) if @targets
        stops = stops.order(:id).lock.includes(:customer).to_a
        return [] if stops.empty?

        absences = @company.driver_absences.covering_date(@date).index_by(&:driver_id)
        drivers = @company.active_drivers.includes(:usual_vehicle).select { |driver| !absences.key?(driver.id) && driver.works_on?(@date) }.index_by(&:id)
        buckets = stops.group_by do |stop|
          usual = stop.water_schedule_snapshot? ? stop.water_usual_driver_id : stop.customer.usual_driver_id
          effective = absences.key?(usual) ? absences[usual].replacement_driver_id : usual
          drivers[effective]
        end
        buckets.delete(nil)
        routes = @company.delivery_routes.for_date(@date).active.where.not(driver_id: nil).order(:id).group_by(&:driver_id)
        buckets.filter_map do |driver, group|
          existing = routes.fetch(driver.id, [])
          next if existing.any? { |route| route.status != "draft" } || existing.many?
          route = existing.first
          if route
            existing_ids = route.stops.order(:id).pluck(:id)
            @company.stops.where(id: existing_ids).order(:id).lock.load
            route.lock!
            next unless route.status == "draft" && route.stops.order(:id).pluck(:id) == existing_ids
            next if route.stops.where.not(status: %w[pending skipped]).exists?
          end
          initial = route.nil? || route.stops.empty?
          route ||= create_route(driver)
          position = route.stops.maximum(:position).to_i
          group.sort_by { |stop| [ stop.water_usual_order.nil? ? 1 : 0, stop.water_usual_order || 0, stop.id ] }.each do |stop|
            position += 1
            stop.update!(delivery_route: route, position: position)
          end
          new_ids = group.map(&:id)
          RouteEstimator.new(route).call(optimize: false, only_stop_ids: (new_ids unless initial))
          route
        end
      end
    end

    private

    def create_route(driver)
      vehicle = driver.usual_vehicle if @company.use_vehicles? && driver.usual_vehicle&.status == "active"
      @company.delivery_routes.create!(scheduled_date: @date, driver: driver, vehicle: vehicle, status: "draft",
        departure_time: driver.shift_for(@date)&.dig("start").presence || @company.default_departure_time,
        origin_type: @company.depot_coordinates ? "depot" : "first_stop",
        return_to_depot: @company.depot_coordinates.present? && @company.return_to_depot?)
    end
  end
end
