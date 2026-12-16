module Routing
  class TimeWindowEvaluator
    MORNING_CUTOFF_MIN = 12 * 60
    AFTERNOON_START_MIN = 12 * 60

    Result = Struct.new(:total_cost, :total_distance_km, :total_duration_minutes, :finish_minutes, :stop_timings, keyword_init: true)
    StopTiming = Struct.new(:stop, :arrival_minutes, :service_start_minutes, :out_of_window, keyword_init: true)

    class TravelMatrix
      def initialize(stops, depot_coord:, street_factor: nil)
        @index_by_id = {}
        stops.each_with_index { |stop, idx| @index_by_id[stop.object_id] = idx }
        n = stops.size
        coords = stops.map(&:coordinates)

        @depot_to_stop_dist = Array.new(n)
        @depot_to_stop_min = Array.new(n)
        @stop_to_depot_dist = Array.new(n)
        @stop_to_depot_min = Array.new(n)

        if depot_coord.present?
          coords.each_with_index do |coord, idx|
            @depot_to_stop_dist[idx] = DistanceCalculator.street_distance_km(depot_coord, coord, street_factor: street_factor)
            @depot_to_stop_min[idx] = DistanceCalculator.travel_minutes(depot_coord, coord, street_factor: street_factor)
            @stop_to_depot_dist[idx] = DistanceCalculator.street_distance_km(coord, depot_coord, street_factor: street_factor)
            @stop_to_depot_min[idx] = DistanceCalculator.travel_minutes(coord, depot_coord, street_factor: street_factor)
          end
        end

        @pair_dist = Array.new(n) { Array.new(n, 0.0) }
        @pair_min = Array.new(n) { Array.new(n, 0.0) }

        (0...n).each do |i|
          ((i + 1)...n).each do |j|
            dist = DistanceCalculator.street_distance_km(coords[i], coords[j], street_factor: street_factor)
            mins = DistanceCalculator.travel_minutes(coords[i], coords[j], street_factor: street_factor)
            @pair_dist[i][j] = @pair_dist[j][i] = dist
            @pair_min[i][j] = @pair_min[j][i] = mins
          end
        end
      end

      def index_for(stop)
        @index_by_id[stop.object_id]
      end

      def depot_to_stop_dist(idx)
        @depot_to_stop_dist[idx]
      end

      def depot_to_stop_min(idx)
        @depot_to_stop_min[idx]
      end

      def stop_to_depot_dist(idx)
        @stop_to_depot_dist[idx]
      end

      def stop_to_depot_min(idx)
        @stop_to_depot_min[idx]
      end

      def pair_dist(i, j)
        @pair_dist[i][j]
      end

      def pair_min(i, j)
        @pair_min[i][j]
      end
    end

    def self.parse_minutes(time_or_str)
      return nil if time_or_str.blank?
      if time_or_str.respond_to?(:hour)
        (time_or_str.hour * 60) + time_or_str.min
      else
        h, m = time_or_str.to_s.split(":").map(&:to_i)
        (h * 60) + m
      end
    end

    def self.format_clock(total_minutes)
      rounded = total_minutes.round
      hours = (rounded / 60) % 24
      mins = rounded % 60
      format("%02d:%02d", hours, mins)
    end

    def initialize(departure_time:, service_minutes:, depot_coord: nil, origin_type: "depot", return_to_depot: true, street_factor: nil)
      @departure_minutes = self.class.parse_minutes(departure_time) || (8 * 60)
      @service_minutes = service_minutes.to_i
      @depot_coord = depot_coord
      @origin_type = origin_type
      @return_to_depot = return_to_depot
      @street_factor = street_factor
    end

    def build_matrix(stops)
      TravelMatrix.new(stops, depot_coord: @depot_coord, street_factor: @street_factor)
    end

    def evaluate(stops, matrix: nil)
      current_min = @departure_minutes.to_f
      current_coord = (@origin_type == "depot" && @depot_coord.present?) ? @depot_coord : nil
      prev_idx = nil
      total_distance = 0.0
      total_cost = 0.0
      timings = []

      stops.each_with_index do |stop, idx|
        coord = stop.coordinates
        stop_idx = matrix&.index_for(stop)

        if idx > 0 || (@origin_type == "depot" && current_coord.present?)
          dist, travel = leg_distance_and_minutes(matrix, prev_idx, stop_idx, current_coord, coord)
          total_distance += dist
          current_min += travel
          total_cost += travel
        end

        penalty, service_start, out_of_window = score_stop(stop, current_min)
        total_cost += penalty
        timings << StopTiming.new(
          stop: stop,
          arrival_minutes: current_min,
          service_start_minutes: service_start,
          out_of_window: out_of_window
        )

        current_min = service_start + @service_minutes
        if coord.present?
          current_coord = coord
          prev_idx = stop_idx
        end
      end

      if @return_to_depot && @origin_type == "depot" && @depot_coord.present? && stops.any?
        back_dist, back_min = return_distance_and_minutes(matrix, prev_idx, current_coord)
        total_distance += back_dist
        current_min += back_min
        total_cost += back_min
      end

      Result.new(
        total_cost: total_cost,
        total_distance_km: total_distance.round(2),
        total_duration_minutes: (current_min - @departure_minutes).ceil,
        finish_minutes: current_min.ceil,
        stop_timings: timings
      )
    end

    private

    def leg_distance_and_minutes(matrix, prev_idx, stop_idx, current_coord, coord)
      if matrix && stop_idx
        if prev_idx
          return [ matrix.pair_dist(prev_idx, stop_idx), matrix.pair_min(prev_idx, stop_idx) ]
        elsif @origin_type == "depot" && @depot_coord.present?
          return [ matrix.depot_to_stop_dist(stop_idx), matrix.depot_to_stop_min(stop_idx) ]
        end
      end

      [
        DistanceCalculator.street_distance_km(current_coord, coord, street_factor: @street_factor),
        DistanceCalculator.travel_minutes(current_coord, coord, street_factor: @street_factor)
      ]
    end

    def return_distance_and_minutes(matrix, prev_idx, current_coord)
      if matrix
        return [ matrix.stop_to_depot_dist(prev_idx), matrix.stop_to_depot_min(prev_idx) ] if prev_idx
        return [ 0.0, 0.0 ]
      end

      [
        DistanceCalculator.street_distance_km(current_coord, @depot_coord, street_factor: @street_factor),
        DistanceCalculator.travel_minutes(current_coord, @depot_coord, street_factor: @street_factor)
      ]
    end

    def score_stop(stop, arrival_min)
      mode = stop.time_window_mode.presence || "any"
      case mode
      when "window"
        win_start = self.class.parse_minutes(stop.window_start)
        win_end = self.class.parse_minutes(stop.window_end)
        return [ 0.0, arrival_min, false ] unless win_start && win_end

        service_start = [ arrival_min, win_start.to_f ].max
        wait_penalty = [ win_start - arrival_min, 0.0 ].max * 0.6
        if service_start > win_end
          late_by = service_start - win_end
          [ wait_penalty + 5000.0 + (late_by * 100.0), service_start, true ]
        else
          [ wait_penalty, service_start, false ]
        end
      when "preferred"
        pref = self.class.parse_minutes(stop.preferred_time)
        return [ 0.0, arrival_min, false ] unless pref

        diff = (arrival_min - pref).abs
        [ diff * 1.25, arrival_min, false ]
      when "morning"
        late = [ arrival_min - MORNING_CUTOFF_MIN, 0.0 ].max
        [ late * 2.5, arrival_min, false ]
      when "afternoon"
        early = [ AFTERNOON_START_MIN - arrival_min, 0.0 ].max
        [ early * 1.5, arrival_min, false ]
      else
        [ 0.0, arrival_min, false ]
      end
    end
  end
end
