module Routing
  class RouteEstimator
    def initialize(delivery_route)
      @route = delivery_route
      @company = delivery_route.company
    end

    def call(optimize: false, only_stop_ids: nil)
      ActiveRecord::Base.transaction do
        @route.stops.order(:id).each(&:lock!)
        @route.lock!
        stops = @route.stops.where.not(status: "skipped").includes(:customer).ordered.to_a
        if stops.empty?
          @route.update!(
            estimated_distance_km: 0,
            estimated_duration_minutes: 0,
            estimated_finish_time: @route.departure_time
          )
          next @route
        end

        evaluator = TimeWindowEvaluator.new(
          departure_time: @route.departure_time,
          service_minutes: @company.default_service_minutes,
          depot_coord: @company.routing_depot_coordinates,
          origin_type: @route.origin_type,
          return_to_depot: @route.return_to_depot
        )

        ordered_stops = if optimize && @company.water_delivery?
          located = stops.select { |stop| stop.coordinates.present? }
          optimized = TwoOptOptimizer.new(evaluator).optimize(located).each
          stops.map { |stop| stop.coordinates.present? ? optimized.next : stop }
        elsif optimize
          TwoOptOptimizer.new(evaluator).optimize(stops)
        else
          stops
        end
        evaluation = evaluator.evaluate(ordered_stops)

        ActiveRecord::Base.transaction do
          evaluation.stop_timings.each_with_index do |timing, index|
            next if only_stop_ids && !only_stop_ids.include?(timing.stop.id)

            attributes = { estimated_arrival_time: TimeWindowEvaluator.format_clock(timing.service_start_minutes),
              out_of_window: timing.out_of_window }
            attributes[:position] = index + 1 unless only_stop_ids
            timing.stop.update!(attributes)
          end

          @route.update!(
            estimated_distance_km: evaluation.total_distance_km,
            estimated_duration_minutes: evaluation.total_duration_minutes,
            estimated_finish_time: TimeWindowEvaluator.format_clock(evaluation.finish_minutes)
          )
        end

        @route
      end
    end
  end
end
