module Routing
  # Inserta visitas sin mover las realizadas ni cambiar el orden relativo existente.
  class InsertPendingStops
    def initialize(route, stops)
      @route = route
      @stops = stops
    end

    def call
      existing = @route.stops.where.not(id: @stops.map(&:id)).where.not(status: "skipped").includes(:customer).ordered.to_a
      last_resolved = existing.rindex { |stop| stop.status != "pending" }
      fixed_count = last_resolved ? last_resolved + 1 : 0
      fixed_count += 1 if @route.status == "in_progress" && existing[fixed_count]
      order = existing.dup
      evaluator = TimeWindowEvaluator.new(departure_time: @route.departure_time,
        service_minutes: @route.company.default_service_minutes,
        depot_coord: @route.company.routing_depot_coordinates, origin_type: @route.origin_type,
        return_to_depot: @route.return_to_depot)

      @stops.each do |stop|
        if stop.coordinates.nil? || order.empty?
          order << stop
          next
        end
        positions = (fixed_count..order.size).to_a
        if positions.size > 30
          positions = positions.min_by(12) do |index|
            before = index.zero? ? @route.company.routing_depot_coordinates : order[index - 1]&.coordinates
            after = order[index]&.coordinates
            detour = DistanceCalculator.street_distance_km(before, stop.coordinates) +
              DistanceCalculator.street_distance_km(stop.coordinates, after)
            detour -= DistanceCalculator.street_distance_km(before, after) if before && after
            detour
          end
          positions |= [ fixed_count, order.size ]
        end
        candidates = positions.map do |index|
          candidate = order.dup.insert(index, stop)
          [ evaluator.evaluate(candidate).total_cost, index ]
        end
        order.insert(candidates.min_by { |cost, index| [ cost, index ] }.last, stop)
      end

      order.each_with_index do |stop, index|
        stop.update!(delivery_route: @route, position: index + 1) if stop.delivery_route_id != @route.id || stop.position != index + 1
      end
      RouteEstimator.new(@route).call
      @route
    end
  end
end
