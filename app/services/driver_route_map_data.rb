class DriverRouteMapData
  def initialize(run:, visits:)
    @run, @visits = run, visits
  end

  def stops
    @visits.map do |visit|
      orders = visit.delivery_orders.to_a
      point = visit.current_customer_location? ? visit.customer : nil
      {
        id: visit.id, position: visit.position, name: visit.customer_name,
        address: visit.customer_address, window: visit_time(visit), notes: visit.notes,
        latitude: point&.latitude&.to_f, longitude: point&.longitude&.to_f,
        status: visit.status, outcome: VisitOutcome.call(visit, orders: orders), order_count: orders.size,
        orders: orders.map { |order| { id: order.id, status: order.status, fulfillment: order.fulfillment_result } },
        items: visit.delivery_items.map { |item| { description: item.description, unit: item.unit,
          planned_quantity: item.planned_quantity.to_s, delivered_quantity: item.delivered_quantity&.to_s } }
      }
    end
  end

  def geometry
    return @geometry if defined?(@geometry)
    @geometry = current_geometry
  end

  def planned_finish
    return unless geometry
    seconds = current_result&.dig("finish")
    return unless seconds.is_a?(Numeric) && seconds.finite? && seconds.between?(0, 604_800)
    day = @run.scheduled_date
    ActiveSupport::TimeZone[@run.company.time_zone].local(day.year, day.month, day.day).advance(seconds: seconds)
  end

  private

  def current_geometry
    return unless @run && @run.route_publication&.state.in?(%w[ready manual])
    candidate = current_result&.dig("geometry")
    return unless valid_geometry?(candidate)
    candidate
  end

  def proposal
    @proposal ||= @run.route_optimization_proposals.where(status: "applied").order(applied_at: :desc, id: :desc).first
  end

  def current_result
    return @current_result if defined?(@current_result)
    @current_result = if proposal && proposal.result["dataset_identity"] == RouteOptimization::Dataset.identity &&
        RouteGeometryFingerprint.matches?(@run, proposal.result["map_fingerprint"])
      proposal.result.dig("proposed")
    elsif (manual = @run.manual_route_calculation)&.current_for?(@run)
      manual.result
    end
  end

  def visit_time(visit)
    schedule = visit.delivery_orders.first || visit.delivery_schedule
    return "Sin horario indicado" unless schedule
    return "Por la mañana" if schedule.time_preference == "morning"
    return "Por la tarde" if schedule.time_preference == "afternoon"
    [ schedule.try(:window_start), schedule.try(:window_end) ].compact.map { |time| time.strftime("%H:%M") }.join("–").presence ||
      schedule.try(:preferred_time)&.strftime("%H:%M") || "Sin horario indicado"
  end

  def valid_geometry?(value)
    points = value.is_a?(Hash) && value["type"] == "LineString" && value["coordinates"]
    points.is_a?(Array) && points.size.between?(2, 100_000) && points.all? do |point|
      point.is_a?(Array) && point.size == 2 && point.all? { |coordinate| coordinate.is_a?(Numeric) && coordinate.finite? } &&
        point[0].between?(-180, 180) && point[1].between?(-90, 90)
    end
  end
end
