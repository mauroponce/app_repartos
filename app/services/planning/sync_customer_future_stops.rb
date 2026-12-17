module Planning
  class SyncCustomerFutureStops
    def initialize(customer:, previous_usual_driver_id:)
      @customer = customer
      @previous_usual_driver_id = previous_usual_driver_id
    end

    def call
      future_stops = @customer.stops
        .where("scheduled_date >= ?", Date.current)
        .where.not(customer_schedule_id: nil)
        .where(status: "pending")
        .includes(:customer_schedule, :delivery_route)
        .to_a
      return if future_stops.empty?

      affected_draft_routes = []
      remaining_stops = []

      future_stops.each do |stop|
        schedule_valid = @customer.active? && stop.customer_schedule&.active? && stop.customer_schedule.occurs_on?(stop.scheduled_date)
        if !schedule_valid && untouched_draft_or_unassigned?(stop)
          affected_draft_routes << stop.delivery_route if stop.delivery_route&.status == "draft"
          stop.destroy!
        else
          remaining_stops << stop
        end
      end

      stops_to_reroute = []
      if @customer.usual_driver_id != @previous_usual_driver_id
        remaining_stops.each do |stop|
          if stop.delivery_route_id.nil?
            stops_to_reroute << stop if @customer.usual_driver_id.present?
          elsif stop.delivery_route&.status == "draft" && @previous_usual_driver_id.present? && stop.delivery_route.driver_id == @previous_usual_driver_id
            affected_draft_routes << stop.delivery_route
            stop.update!(delivery_route_id: nil, position: 0, estimated_arrival_time: nil, out_of_window: false)
            stops_to_reroute << stop if @customer.usual_driver_id.present?
          end
        end
      end

      cleanup_draft_routes!(affected_draft_routes)

      if @customer.usual_driver_id.present? && stops_to_reroute.any?
        stops_to_reroute.group_by(&:scheduled_date).each do |date, date_stops|
          Routing::ClusterPlanner.new(
            company: @customer.company,
            scheduled_date: date,
            stops: date_stops,
            assign_floating: false
          ).call
        end
      end
    end

    private

    def untouched_draft_or_unassigned?(stop)
      return false unless stop.delivery_route_id.nil? || stop.delivery_route&.status == "draft"

      stop.remito_number.blank? && stop.merchandise_summary.blank? && stop.amount_to_collect.nil?
    end

    def cleanup_draft_routes!(routes)
      routes.compact.uniq(&:id).each do |route|
        if route.stops.reload.empty?
          route.destroy!
        else
          route.recalculate_estimates!
        end
      end
    end
  end
end
