class IncidentAlerts
  def self.evaluate_company(company, now: Time.current)
    return unless company.local_date == now.in_time_zone(company.time_zone).to_date
    runs = company.delivery_runs.published_to_driver.where(scheduled_date: company.local_date,
      status: %w[assigned in_progress completed]).includes(:driver, visits: [ :customer, :delivery_schedule, :delivery_orders ]).to_a
    locations = company.driver_locations.where(user_id: runs.map(&:driver_id)).index_by(&:user_id)
    runs.each do |run|
      evaluate_run(company, run, location: locations[run.driver_id], now: now)
    end
    company.incidents.unresolved.where(source: %w[manual automatic]).where("outcome IS NULL OR outcome <> 'automatic'")
      .where(status: %w[open needs_decision]).where("incidents.created_at <= ?", now - 30.minutes).includes(:delivery_run, :driver, :customer).find_each do |incident|
        next if incident.assigned_to_id
        create(company, key: "unattended:#{incident.id}", run: incident.delivery_run, driver: incident.driver,
          customer: incident.customer, title: "Reporte sin atender", detail: "La incidencia ##{incident.id} lleva más de 30 minutos sin responsable.",
          at: now, context: { incident_id: incident.id, reported_at: incident.created_at.iso8601 })
      end
  end

  def self.evaluate_run(company, run, location:, now:)
    zone = ActiveSupport::TimeZone[company.time_zone]
    departure = run.planning_departure.presence || company.routing_departure
    if departure && run.declared_started_at
      hour, minute = departure.split(":").map(&:to_i)
      planned = zone.local(run.scheduled_date.year, run.scheduled_date.month, run.scheduled_date.day, hour, minute)
      if run.declared_started_at >= planned + 15.minutes
        create(company, key: "late_departure:#{run.id}:#{run.declared_started_at.to_i}", run: run, driver: run.driver,
          title: "Salida demorada", detail: "El inicio de la vuelta se declaró #{((run.declared_started_at - planned) / 60).floor} minutos después de la salida planificada.",
          at: now, context: { planned_at: planned.iso8601, declared_started_at: run.declared_started_at.iso8601 })
      end
    end

    if run.in_progress? && run.declared_started_at && !run.declared_finished_at && run.driver&.last_work_sync_at &&
        run.driver.last_work_sync_at >= run.declared_started_at && run.driver.last_work_sync_at <= now - 15.minutes
      last = run.driver.last_work_sync_at
      create(company, key: "sync_gap:#{run.id}:#{last.to_i}", run: run, driver: run.driver,
        title: "Sin sincronización reciente", detail: "No se confirmó una sincronización de esta vuelta durante 15 minutos.",
        at: now, context: { last_work_sync_at: last.iso8601 })
    end

    run.visits.each do |visit|
      next unless visit.arrived_at && visit.arrived_at <= now - 30.minutes
      if visit.unloading_finished_at
        next unless visit.unloading_finished_at > visit.arrived_at + 30.minutes
      else
        next unless run.in_progress? && !run.declared_finished_at && visit.pending?
      end
      create(company, key: "long_stop:#{visit.id}:#{visit.arrived_at.to_i}", run: run, visit: visit, driver: run.driver,
        customer: visit.customer, title: "Parada prolongada", detail: "La llegada registrada a #{visit.customer_name} superó los 30 minutos sin cierre de descarga.",
        at: now, context: { arrived_at: visit.arrived_at.iso8601, unloading_finished_at: visit.unloading_finished_at&.iso8601 })
    end

    if run.declared_finished_at && run.visits.any?(&:pending?)
      create(company, key: "closed_pending:#{run.id}:#{run.declared_finished_at.to_i}", run: run, driver: run.driver,
        title: "Cierre con paradas pendientes", detail: "La vuelta se declaró finalizada con #{run.visits.count(&:pending?)} paradas sin resultado confirmado.",
        at: now, context: { declared_finished_at: run.declared_finished_at.iso8601, pending_visit_ids: run.visits.select(&:pending?).map(&:id) })
    end

    return unless location&.fresh?
    data = location.eta_data
    return unless data["run_id"] == run.id && data["signature"] == OperationsEta.signature(run)
    calculated = Time.iso8601(data.fetch("calculated_at"))
    return unless calculated >= DriverLocation::FRESH_FOR.ago
    estimates = Array(data["stops"]).index_by { |stop| stop["visit_id"] }
    run.visits.select(&:pending?).each do |visit|
      estimate = estimates[visit.id]
      next unless estimate && estimate["arrival_at"]
      arrival = Time.iso8601(estimate["arrival_at"])
      windows = visit.delivery_orders.filter_map(&:window_end)
      windows << visit.delivery_schedule.window_end if windows.empty? && visit.delivery_schedule&.window_end
      deadline_time = windows.min
      next unless deadline_time
      deadline = zone.local(run.scheduled_date.year, run.scheduled_date.month, run.scheduled_date.day,
        deadline_time.hour, deadline_time.min, deadline_time.sec)
      next unless arrival > deadline
      create(company, key: "window:#{visit.id}:#{deadline.to_i}", run: run, visit: visit, driver: run.driver,
        customer: visit.customer, title: "Llegada posterior a la ventana", detail: "ETA con GPS voluntario y OSRM: #{arrival.in_time_zone(zone).strftime('%H:%M')}; ventana hasta #{deadline.in_time_zone(zone).strftime('%H:%M')}.",
        at: now, context: { eta_calculated_at: calculated.iso8601, arrival_at: arrival.iso8601, window_end_at: deadline.iso8601 })
    end
  rescue KeyError, ArgumentError
    nil
  end

  def self.create(company, key:, run:, title:, detail:, at:, context:, driver: nil, visit: nil, customer: nil)
    source_key = "alert:#{key}"
    return if company.incidents.exists?(source_key: source_key)
    company.incidents.create!(source_key: source_key, source: "automatic", outcome: "automatic",
      kind: "other", cause_name: title, description: detail, priority: "normal", status: "open",
      delivery_run: run, visit: visit, driver: driver, customer: customer, occurred_at: at,
      context: context.merge(alert_condition: key.split(":").first)).tap do |incident|
      company.workflow_events.create!(incident: incident, action: "detected", message: detail)
    end
  rescue ActiveRecord::RecordNotUnique
    nil
  end

  private_class_method :evaluate_run, :create
end
