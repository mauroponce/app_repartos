module Routing
  # Respeta el orden habitual inicial e inserta visitas nuevas sin mover el recorrido conocido.
  class WaterSchedulePlanner
    def initialize(company:, scheduled_date:, stops: nil, include_manual: false)
      @company, @date, @targets = company, scheduled_date, stops
      @include_manual = include_manual
    end

    def call
      @company.with_lock("FOR NO KEY UPDATE") do
        stops = @company.stops.for_date(@date).where(delivery_route_id: nil, status: "pending")
          .where("water_schedule_snapshot = ? OR customer_schedule_id IS NULL", true)
        stops = stops.where(id: Array(@targets).map(&:id)) if @targets
        stops = stops.order(:id).lock.includes(:customer).to_a
        stops.reject!(&:assignment_locked?) unless @include_manual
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
          next if existing.any? { |route| !route.editable? && route.status != "in_progress" } || existing.many?
          route = existing.first
          if route
            existing_ids = route.stops.order(:id).pluck(:id)
            @company.stops.where(id: existing_ids).order(:id).lock.load
            route.lock!
            next unless (route.editable? || route.status == "in_progress") && route.stops.order(:id).pluck(:id) == existing_ids
          end
          initial = route.nil? || route.stops.empty?
          route ||= create_route(driver)
          ordered = group.sort_by { |stop| [ stop.water_usual_order.nil? ? 1 : 0, stop.water_usual_order || 0, stop.id ] }
          if initial
            ordered.each_with_index { |stop, index| stop.update!(delivery_route: route, position: index + 1) }
            RouteEstimator.new(route).call(optimize: ordered.all? { |stop| stop.water_usual_order.nil? })
          else
            InsertPendingStops.new(route, ordered).call
          end
          route
        end
      end
    end

    private

    def create_route(driver)
      @company.delivery_routes.create!(scheduled_date: @date, driver: driver, status: "draft",
        departure_time: driver.shift_for(@date)&.dig("start").presence || @company.default_departure_time,
        origin_type: @company.routing_depot_coordinates ? "depot" : "first_stop",
        return_to_depot: @company.routing_depot_coordinates.present? && @company.return_to_depot?)
    end
  end
end
