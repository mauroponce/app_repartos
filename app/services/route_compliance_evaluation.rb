# Evaluates an applied OSRM plan without making network calls from the dashboard.
# Without GPS, the remaining calculation is an explicitly hypothetical scenario:
# the driver starts the next leg now from the last confirmed stop (or depot).
class RouteComplianceEvaluation
  attr_reader :state, :detail, :remaining_seconds, :driving_seconds, :service_seconds,
    :waiting_seconds, :available_seconds, :scenario_finish_at, :planned_finish_at

  def scenario_arrival_at(visit_id)
    @scenario_arrivals&.[](visit_id)
  end

  def initialize(run:, proposal:, now:, gps_data: {})
    @run, @proposal, @now, @gps_data = run, proposal, now, gps_data
    @zone = ActiveSupport::TimeZone[run.company.time_zone]
    @visits = run.visits.to_a
    @pending = @visits.select(&:pending?)
    @state = "No evaluable"
    @detail = "#{count_label}. No hay datos viales vigentes para estimar el trabajo restante."
    if @visits.empty?
      @detail = "La hoja no tiene paradas para evaluar."
      return
    end
    return completed! if @pending.empty?
    if run.scheduled_date < run.company.local_date
      @detail = "#{count_label}. La fecha de reparto ya pasó; revisá el cierre y las sincronizaciones pendientes. No se proyecta un atraso actual."
      return
    end

    if run.scheduled_date == run.company.local_date && (expired = expired_window)
      @state = "Fuera de horario"
      @detail = "Ventana obligatoria vencida a las #{clock(expired)}; #{count_label}. El resultado puede estar guardado sin conexión."
      return
    end

    current = current_plan?
    return evaluate_gps_without_plan if !current && @gps_data["complete"] && @gps_data["finish_at"]
    return unless current
    calculate_plan
    evaluate
  rescue ArgumentError, TypeError, KeyError
    @state = "No evaluable"
    @detail = "#{count_label}. Los datos del cálculo vial no se pudieron verificar."
  end

  private

  def completed!
    @state = "Completada"
    @detail = "Todas las paradas tienen un resultado confirmado por el servidor."
  end

  def count_label
    "#{@pending.size} #{@pending.size == 1 ? 'parada pendiente de confirmar' : 'paradas pendientes de confirmar'}"
  end

  def clock(time)
    time.in_time_zone(@zone).strftime("%H:%M")
  end

  def local_time(value)
    return unless value
    date = @run.scheduled_date
    @zone.local(date.year, date.month, date.day, value.hour, value.min, value.sec)
  end

  def expired_window
    @pending.flat_map do |visit|
      windows = visit.delivery_orders.filter_map { |order| local_time(order.window_end) }
      windows << local_time(visit.delivery_schedule.window_end) if windows.empty? && visit.delivery_schedule&.window_end
      windows
    end.select { |limit| limit < @now }.min
  end

  def current_plan?
    return false unless @run.route_publication&.state.in?(%w[ready manual])
    result = @proposal&.result
    if @proposal&.status == "applied" && result.is_a?(Hash) && result["dataset_identity"].present? &&
        result["dataset_identity"] == RouteOptimization::Dataset.identity && RouteGeometryFingerprint.matches?(@run, result["map_fingerprint"])
      @plan = result["proposed"]
    elsif (manual = @run.manual_route_calculation)&.current_for?(@run)
      @plan = manual.result
      @manual_plan = true
    end
    @plan.is_a?(Hash) && (@plan["feasible"] == true || @manual_plan) && @plan["visit_ids"] == @visits.map(&:id) &&
      @plan["stops"].is_a?(Array) && @plan["stops"].size == @visits.size && @plan["stops"].all? { |stop| stop.is_a?(Hash) }
  end

  def number(value)
    raise ArgumentError unless value.is_a?(Numeric) && value.finite? && value.between?(0, 604_800)
    value.to_f
  end

  def calculate_plan
    departure = number(@plan.fetch("departure"))
    finish = number(@plan.fetch("finish"))
    day = @run.scheduled_date
    midnight = @zone.local(day.year, day.month, day.day)
    @planned_departure_at = midnight + departure
    @planned_finish_at = midnight + finish
    first_pending = @visits.index(&:pending?)
    # A non-contiguous result cannot reuse the old consecutive road legs.
    raise ArgumentError unless @visits.drop(first_pending).all?(&:pending?)
    @driving_seconds = 0.0
    @service_seconds = 0.0
    @legs = []
    @plan["stops"].each_with_index do |stop, index|
      raise ArgumentError unless stop["id"] == @visits[index].id
      arrival = number(stop.fetch("arrival"))
      service_start = number(stop.fetch("service_start"))
      stop_finish = number(stop.fetch("finish"))
      previous_finish = index.zero? ? departure : number(@plan["stops"][index - 1].fetch("finish"))
      drive = arrival - previous_finish
      wait = service_start - arrival
      service = stop_finish - service_start
      raise ArgumentError if [ drive, wait, service ].any?(&:negative?)
      next if index < first_pending
      @legs << [ drive, service, @visits[index] ]
      @driving_seconds += drive
      @service_seconds += service
    end
    return_drive = finish - number(@plan["stops"].last.fetch("finish"))
    raise ArgumentError if return_drive.negative?
    @driving_seconds += return_drive
    @remaining_seconds = @driving_seconds + @service_seconds
    @workday_end = midnight + departure + @run.company.routing_workday_minutes.minutes if @run.company.routing_workday_minutes
    @available_seconds = [ @workday_end - @now, 0 ].max if @workday_end && @run.scheduled_date == @run.company.local_date
    @scenario_finish_at = scenario_finish(return_drive)
  end

  def scenario_finish(return_drive)
    start = if @run.scheduled_date > @run.company.local_date
      @zone.local(@run.scheduled_date.year, @run.scheduled_date.month, @run.scheduled_date.day) + number(@plan.fetch("departure"))
    else
      [ @now, @zone.local(@run.scheduled_date.year, @run.scheduled_date.month, @run.scheduled_date.day) + number(@plan.fetch("departure")) ].max
    end
    @scenario_arrivals = {}
    @waiting_seconds = 0.0
    @legs.each do |drive, service, visit|
      start += drive
      starts = visit.delivery_orders.filter_map { |order| local_time(order.window_start) }
      starts << local_time(visit.delivery_schedule.window_start) if starts.empty? && visit.delivery_schedule&.window_start
      service_start = [ start, *starts ].max
      @waiting_seconds += service_start - start
      start = service_start
      @scenario_arrivals[visit.id] = start
      start += service
    end
    start + return_drive
  end

  def evaluate
    data = @gps_data
    if data["complete"] && data["finish_at"]
      finish = Time.iso8601(data.fetch("finish_at"))
      issue = gps_window_issue
      @state = issue || @workday_end && finish > @workday_end ? "En riesgo" : @workday_end ? "En horario" : "No evaluable"
      @detail = "#{count_label}. Fin estimado #{clock(finish)} con GPS reciente y OSRM#{@workday_end ? "; jornada hasta #{clock(@workday_end)}" : '; jornada sin configurar'}#{issue ? "; llegada #{clock(issue.first)} posterior a ventana obligatoria #{clock(issue.last)}" : ''}. Sin tráfico en vivo."
      return
    end
    window_issue = @legs.filter_map do |_, _, visit|
      limits = visit.delivery_orders.filter_map { |order| local_time(order.window_end) }
      limits << local_time(visit.delivery_schedule.window_end) if limits.empty? && visit.delivery_schedule&.window_end
      limit = limits.find { |value| @scenario_arrivals.fetch(visit.id) > value }
      [ @scenario_arrivals.fetch(visit.id), limit ] if limit
    end.first
    if window_issue || @workday_end && @scenario_finish_at > @workday_end
      @state = "En riesgo"
    elsif @run.scheduled_date > @run.company.local_date || (@visits.all?(&:pending?) && @workday_end && @now < @planned_departure_at)
      @state = @workday_end ? "En horario" : "No evaluable"
    else
      @state = "Sin información reciente"
    end
    @detail = "#{count_label}. Trabajo restante mínimo: #{(@remaining_seconds / 60).ceil} min " \
      "(conducción #{(@driving_seconds / 60).ceil}, atención #{(@service_seconds / 60).ceil}); espera hipotética por ventanas #{(@waiting_seconds / 60).ceil} min; " \
      "escenario desde la última parada confirmada: #{clock(@scenario_finish_at)}#{@workday_end ? "; jornada hasta #{clock(@workday_end)}" : '; jornada sin configurar'}. " \
      "#{window_issue ? "Llegada hipotética #{clock(window_issue.first)} posterior a ventana obligatoria #{clock(window_issue.last)}. " : ''}" \
      "La posición real y la hora de ejecución pueden diferir por sincronización tardía; no se usa GPS."
  rescue ArgumentError
    @state = "No evaluable"
    @detail = "#{count_label}. La estimación vial no permite evaluar el recorrido."
  end

  def evaluate_gps_without_plan
    finish = Time.iso8601(@gps_data.fetch("finish_at"))
    departure = @run.planning_departure || @run.company.routing_departure
    hour, minute = departure.split(":").map(&:to_i)
    day = @run.scheduled_date
    workday = @run.company.routing_workday_minutes
    limit = @zone.local(day.year, day.month, day.day, hour, minute) + workday.minutes if workday
    issue = gps_window_issue
    @state = issue || limit && finish > limit ? "En riesgo" : limit ? "En horario" : "No evaluable"
    @detail = "#{count_label}. Fin estimado #{clock(finish)} con GPS reciente y OSRM#{limit ? "; jornada hasta #{clock(limit)}" : '; jornada sin configurar'}#{issue ? "; llegada #{clock(issue.first)} posterior a ventana obligatoria #{clock(issue.last)}" : ''}."
  end

  def gps_window_issue
    Array(@gps_data["stops"]).filter_map do |row|
      visit = @pending.find { |stop| stop.id == row["visit_id"] }
      next unless visit && row["arrival_at"]
      arrival = Time.iso8601(row["arrival_at"])
      limits = visit.delivery_orders.filter_map { |order| local_time(order.window_end) }
      limits << local_time(visit.delivery_schedule.window_end) if limits.empty? && visit.delivery_schedule&.window_end
      deadline = limits.find { |time| arrival > time }
      [ arrival, deadline ] if deadline
    end.first
  end
end
