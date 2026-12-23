module TrackingHelper
  def reconciliation_state(route)
    stops = route.stops.reject { |stop| stop.status == "skipped" }
    reconciliation = route.route_reconciliation
    return "Requiere revisión" if reconciliation&.needs_review?(stops: stops)
    return "Rendida" if reconciliation
    return "Sin visitas" if stops.empty?
    return "Borrador" if route.status == "draft"
    return "Pendiente de rendición" if stops.all?(&:closed?)
    return "Pendiente de inicio" if route.status == "published" && stops.none?(&:closed?)

    "En reparto"
  end
end
