class OperationsSnapshot
  attr_reader :company, :now, :date, :runs, :orders, :locations, :counts, :overdue, :changes

  def initialize(company:, now: Time.current, date: company.local_date)
    @company, @now, @date = company, now, date
    @runs = company.delivery_runs.where(scheduled_date: date).where.not(status: :cancelled)
      .includes(:company, :driver, :route_publication, visits: [ :customer, :delivery_schedule, :delivery_items, :delivery_orders ]).order(:id).to_a
    @orders = company.delivery_orders.where(scheduled_date: date).where.not(status: :cancelled)
      .includes({ delivery_order_items: :delivery_item }, visit: [ :delivery_run, :delivery_items, :delivery_orders ]).order(:id).to_a
    active_driver_ids = runs.select { |run| run.status.in?(%w[assigned in_progress]) && run.driver&.active? }.map(&:driver_id)
    @locations = company.driver_locations.joins(:user).includes(:user).where(users: { location_sharing_enabled: true })
      .where(sharing: true, user_id: active_driver_ids, captured_at: DriverLocation.retention.ago..).index_by(&:user_id)
    @locations = {} unless date == company.local_date
    partial = orders.count { |order| order.needs_attention? && order.fulfillment_result == "partial" }
    @counts = { pending: orders.count(&:pending?), completed: orders.count(&:completed?),
      partial: partial, failed: orders.count(&:needs_attention?) - partial }
    @overdue = orders.select { |order| order.pending? && deadline(order) && deadline(order) < now }
    @changes = company.delivery_dispatch_changes.includes(:user, :delivery_order).order(id: :desc).limit(10)
  end

  def deadline(order)
    time = order.window_end || order.preferred_time
    return unless time
    zone.local(order.scheduled_date.year, order.scheduled_date.month, order.scheduled_date.day, time.hour, time.min, time.sec)
  end

  def estimates(run)
    estimate_data(run).fetch("stops", [])
  end

  def estimate_data(run)
    @estimate_data ||= {}
    @estimate_data[run.id] ||= calculate_estimate_data(run)
  end

  def calculate_estimate_data(run)
    location = locations[run.driver_id]
    data = location&.eta_data || {}
    return {} unless location&.fresh? && data["run_id"] == run.id && data["signature"] == OperationsEta.signature(run)
    return {} unless Time.iso8601(data.fetch("calculated_at")) >= DriverLocation::FRESH_FOR.ago
    data
  rescue KeyError, ArgumentError
    {}
  end

  def run_risk(run)
    return "Fuera de horario" if run.visits.any? { |visit| visit.pending? && visit.delivery_orders.any? { |order| deadline(order)&.<(now) } }
    eta = estimates(run).index_by { |row| row["visit_id"] }
    return "En riesgo" if run.visits.any? { |visit| visit.pending? && visit.delivery_orders.any? { |order| (limit = deadline(order)) && (arrival = eta.dig(visit.id, "arrival_at")) && Time.iso8601(arrival) > limit } }
    data = estimate_data(run)
    if data["complete"] && data["finish_at"] && company.routing_workday_minutes
      departure = run.planning_departure || company.routing_departure
      hour, minute = departure.split(":").map(&:to_i)
      end_of_workday = zone.local(date.year, date.month, date.day, hour, minute) + company.routing_workday_minutes.minutes
      return "En riesgo" if Time.iso8601(data["finish_at"]) > end_of_workday
    end
    return "En horario" if eta.any? && data["complete"] && company.routing_workday_minutes
    return "Sin actualización reciente" if locations[run.driver_id] && !locations[run.driver_id].fresh?
    "Sin información suficiente"
  rescue ArgumentError
    "Sin información suficiente"
  end

  def run_risk_explanation(run)
    pending = run.visits.select(&:pending?)
    count = "#{pending.size} #{pending.size == 1 ? 'parada pendiente' : 'paradas pendientes'}"
    overdue_orders = pending.flat_map(&:delivery_orders).filter_map { |order| [ order, deadline(order) ] if deadline(order)&.<(now) }
    if overdue_orders.any?
      limit = overdue_orders.map(&:last).min
      return "#{overdue_orders.size} pedidos con ventana vencida desde #{local_clock(limit)}; #{count}. El resultado puede cambiar al sincronizar visitas sin conexión."
    end
    arrivals = estimates(run).index_by { |row| row["visit_id"] }
    pending.each do |visit|
      arrival = arrivals.dig(visit.id, "arrival_at")
      next unless arrival
      visit.delivery_orders.each do |order|
        limit = deadline(order)
        next unless limit && Time.iso8601(arrival) > limit
        return "Llegada estimada #{local_clock(Time.iso8601(arrival))} después del límite #{local_clock(limit)}; #{count}. GPS reciente y OSRM, sin tráfico en vivo."
      end
    end
    data = estimate_data(run)
    if data["complete"] && data["finish_at"] && company.routing_workday_minutes
      hour, minute = (run.planning_departure || company.routing_departure).split(":").map(&:to_i)
      limit = zone.local(date.year, date.month, date.day, hour, minute) + company.routing_workday_minutes.minutes
      finish = Time.iso8601(data["finish_at"])
      if finish > limit
        return "Fin estimado #{local_clock(finish)} después del fin de jornada #{local_clock(limit)}; #{count}. GPS reciente y OSRM, sin tráfico en vivo."
      end
      return "Fin estimado #{local_clock(finish)} antes del fin de jornada #{local_clock(limit)}; #{count}. GPS reciente y OSRM, sin tráfico en vivo."
    end
    location = locations[run.driver_id]
    return "#{count}. GPS reciente, pero faltan datos viales o paradas para estimar el final; sin tráfico en vivo." if location&.fresh?
    return "Última posición compartida sin actualización reciente; #{count}. No se estima el avance real." if location
    "#{count}. Sin GPS reciente ni estimación completa; el avance real es desconocido."
  rescue ArgumentError
    "#{count}. Los horarios no se pudieron verificar; el avance real es desconocido."
  end

  def markers
    locations.values.map do |location|
      { id: location.user_id, name: runs.find { |run| run.driver_id == location.user_id }&.driver&.name,
        latitude: location.latitude.to_f, longitude: location.longitude.to_f, fresh: location.fresh?,
        fresh_for_ms: [ ((location.captured_at + DriverLocation::FRESH_FOR - now) * 1000).ceil, 0 ].max,
        captured_at: location.captured_at.in_time_zone(company.time_zone).strftime("%H:%M:%S"), captured_at_iso: location.captured_at.iso8601,
        accuracy: location.accuracy.to_f }
    end
  end

  def destination_runs
    company.delivery_runs.where(scheduled_date: [ date, company.local_date ].max.., status: %w[assigned in_progress])
      .joins(:driver).merge(User.active).includes(:driver).order(:scheduled_date, :id)
  end

  private

  def zone
    ActiveSupport::TimeZone[company.time_zone]
  end

  def local_clock(time)
    time.in_time_zone(zone).strftime("%H:%M")
  end
end
