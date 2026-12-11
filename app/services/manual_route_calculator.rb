class ManualRouteCalculator
  def self.call(run:, client: Osrm::Client.new, allow_executed: false)
    problem = RouteOptimization::Problem.new(run, allow_executed: allow_executed)
    stops = problem.stops
    points = problem.coordinates.dup
    points << points.first if problem.settings["return_to_depot"]
    raise ArgumentError, "Se necesitan dos ubicaciones para trazar el recorrido" if points.size < 2
    road = client.route(points)
    legs = road.fetch("legs")
    elapsed = ActiveSupport::TimeZone[run.company.time_zone].local(run.scheduled_date.year, run.scheduled_date.month, run.scheduled_date.day,
      *problem.settings.fetch("departure").split(":").map(&:to_i)).seconds_since_midnight
    departure = elapsed
    risk = []
    arrivals = stops.each_with_index.map do |stop, index|
      elapsed += legs.fetch(index + (problem.depot_index ? 0 : -1)).fetch("duration") if index.positive? || problem.depot_index
      arrival = elapsed
      elapsed = [ elapsed, stop[:window_start] ].max if stop[:window_start]
      risk << stop[:id] if stop[:window_end] && elapsed > stop[:window_end]
      service_start = elapsed
      elapsed += stop[:service]
      { id: stop[:id], arrival: arrival, service_start: service_start, finish: elapsed }
    end
    elapsed += legs.last.fetch("duration") if problem.settings["return_to_depot"]
    workday = run.company.routing_workday_minutes
    {
      "geometry" => road.fetch("geometry"), "distance" => road.fetch("distance"), "driving" => road.fetch("duration"),
      "departure" => departure, "finish" => elapsed, "visit_ids" => stops.map { |stop| stop[:id] }, "stops" => arrivals,
      "window_risk_ids" => risk, "workday_risk" => workday.present? && elapsed > departure + workday * 60,
      "feasible" => risk.empty? && (!workday || elapsed <= departure + workday * 60),
      "calculation_type" => "manual_order_osrm"
    }
  end
end
