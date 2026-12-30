module Planning
  class RefreshRoutes
    def self.call(routes:, inserted_stops: [])
      routes.compact.uniq(&:id).each do |route|
        next unless route.reload.status.in?(%w[draft published in_progress])

        additions = inserted_stops.select { |stop| stop.delivery_route_id == route.id && stop.status == "pending" }
        if additions.any?
          Routing::InsertPendingStops.new(route, additions).call
        else
          route.recalculate_estimates!
        end
        if route.status == "published" && route.stops.none? && route.sync_operations.none? &&
            route.route_load_movements.none? && route.water_payments.none? && route.incidents.none? &&
            route.route_reconciliation.nil?
          route.update!(status: "cancelled")
        end
        route.make_available! if route.status == "draft"
      end
    end
  end
end
