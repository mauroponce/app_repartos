# The read side for Planificar and a future calendar. An occurrence has one
# identity (schedule/date or order/visit) even when a weekly route is projected.
# Reading a range never calls a generator or writes operational rows.
class PlanningOccurrences
  Occurrence = Data.define(:key, :date, :state, :driver_id, :route_key, :vehicle_id,
    :schedule_ids, :order_ids, :visit_id, :customer_id, :customer_name, :customer_address,
    :package_count, :service_minutes, :time_preference, :preferred_time, :window_start, :window_end)
  Route = Data.define(:key, :date, :state, :driver_id, :vehicle_id, :departure, :finish_seconds,
    :minimum_finish_seconds, :visit_count, :package_count, :capacity, :available_packages, :conflicts)
  DriverDay = Data.define(:date, :driver_id, :visit_count, :run_count, :vehicle_ids,
    :routes, :work_period, :conflicts)

  attr_reader :company, :from, :to, :occurrences, :routes

  def initialize(company:, from:, to:)
    @company = company
    @from = local_date(from)
    @to = local_date(to)
    raise ArgumentError, "El rango de fechas es inválido" if @to < @from
    load_range
  end

  def by_day_and_driver
    @by_day_and_driver ||= begin
      grouped = (@from..@to).to_h { |date| [ date, {} ] }
      @occurrences.each do |item|
        (grouped[item.date][item.driver_id] ||= []) << item
      end
      grouped
    end
  end

  def unassigned
    @occurrences.select { |item| item.driver_id.nil? }
  end

  def driver_day(driver_id:, date:)
    date = local_date(date)
    raise ArgumentError, "La fecha está fuera del rango consultado" unless date.between?(@from, @to)
    driver_id = Integer(driver_id)
    raise ActiveRecord::RecordNotFound unless @drivers.key?(driver_id)
    items = by_day_and_driver.fetch(date).fetch(driver_id, [])
    day_routes = (@routes_by_day_driver ||= @routes.group_by { |route| [ route.date, route.driver_id ] }).fetch([ date, driver_id ], [])
    period = @work_periods[[ driver_id, date.cwday ]]
    DriverDay.new(date: date, driver_id: driver_id, visit_count: items.size,
      run_count: day_routes.size, vehicle_ids: day_routes.filter_map(&:vehicle_id).uniq,
      routes: day_routes, work_period: period && (period.starts_at_minute...period.ends_at_minute),
      conflicts: day_routes.flat_map(&:conflicts).uniq)
  end

  private

  def local_date(value)
    return value.in_time_zone(@company.time_zone).to_date if value.respond_to?(:in_time_zone) && !value.instance_of?(Date)
    Date.iso8601(value.to_s)
  end

  def load_range
    range = @from..@to
    @drivers = @company.users.driver.index_by(&:id)
    @vehicles = @company.vehicles.index_by(&:id)
    @work_periods = @company.driver_work_periods.index_by { |period| [ period.driver_id, period.weekday ] }
    @configured_driver_ids = (@drivers.values.filter_map { |driver| driver.id if driver.work_schedule_configured? } +
      @work_periods.values.map(&:driver_id)).to_set
    @unavailable = @company.vehicle_unavailabilities.where(on_date: range).pluck(:vehicle_id, :on_date).to_set

    orders = @company.delivery_orders.where(scheduled_date: range).order(:id).to_a
    orders_by_visit = orders.select(&:visit_id).group_by(&:visit_id)
    realized_schedule_dates = orders.filter_map { |order| [ order.delivery_schedule_id, order.scheduled_date ] if order.delivery_schedule_id }.to_set
    scheduled_with_order = orders.select { |order| order.delivery_schedule_id && order.visit_id && !order.cancelled? }
      .map { |order| [ order.delivery_schedule_id, order.scheduled_date ] }.to_set
    runs = @company.delivery_runs.where(scheduled_date: range).where.not(status: "cancelled")
      .includes(:company, :route_publication, :weekly_route_template, :manual_route_calculation,
        :route_optimization_proposals, :delivery_run_driver_changes,
        visits: [ :customer, :delivery_schedule, :delivery_orders ]).order(:scheduled_date, :id).to_a
    run_by_visit = runs.flat_map { |run| run.visits.map { |visit| [ visit.id, run ] } }.to_h
    runs.each { |run| run.visits.each { |visit| realized_schedule_dates.add([ visit.delivery_schedule_id, run.scheduled_date ]) if visit.delivery_schedule_id } }
    actual_series_dates = runs.filter_map do |run|
      [ run.weekly_route_template.series_key, run.scheduled_date ] if run.weekly_route_template
    end.to_set

    @occurrences = []
    seen_legacy = Set.new
    runs.each do |run|
      run.visits.each do |visit|
        associated = Array(orders_by_visit[visit.id]).reject(&:cancelled?)
        next if orders_by_visit.key?(visit.id) && associated.empty?
        if associated.empty? && visit.delivery_schedule_id
          identity = [ visit.delivery_schedule_id, run.scheduled_date ]
          next if scheduled_with_order.include?(identity) || seen_legacy.include?(identity)
          seen_legacy.add(identity)
        end
        @occurrences << Occurrence.new(key: "visit:#{visit.id}", date: run.scheduled_date,
          state: run.published_for_follow_up? ? :published : :draft,
          driver_id: run.driver_id, route_key: "run:#{run.id}", vehicle_id: run.vehicle_id,
          schedule_ids: (associated.filter_map(&:delivery_schedule_id) + [ visit.delivery_schedule_id ].compact).uniq,
          order_ids: associated.map(&:id), visit_id: visit.id, customer_id: visit.customer_id,
          customer_name: visit.customer_name, customer_address: visit.customer_address,
          package_count: package_total(associated), service_minutes: associated.sum(&:service_minutes), time_preference: associated.first&.time_preference || "none",
          preferred_time: associated.first&.preferred_time, window_start: associated.first&.window_start,
          window_end: associated.first&.window_end)
      end
    end
    pending_orders = orders.select { |order| order.pending? && (!order.visit_id || !run_by_visit.key?(order.visit_id)) }
    pending_orders.group_by { |order| [ order.scheduled_date, order.planning_key ] }.each_value do |group|
      order = group.first
      @occurrences << Occurrence.new(key: "order:#{order.id}", date: order.scheduled_date,
        state: :unassigned, driver_id: nil, route_key: nil, vehicle_id: nil,
        schedule_ids: group.filter_map(&:delivery_schedule_id).uniq, order_ids: group.map(&:id), visit_id: nil,
        customer_id: order.customer_id, customer_name: order.customer_name, customer_address: order.customer_address,
        package_count: package_total(group), service_minutes: group.sum(&:service_minutes), time_preference: order.time_preference,
        preferred_time: order.preferred_time, window_start: order.window_start, window_end: order.window_end)
    end

    schedules = @company.delivery_schedules.active.joins(:customer).merge(Customer.active).includes(:customer, :delivery_schedule_items)
      .where("starts_on <= ? AND (ends_on IS NULL OR ends_on >= ?)", @to, @from).to_a
    omissions = @company.delivery_schedule_exceptions.where(scheduled_date: range, reason: "omitted")
      .pluck(:delivery_schedule_id, :scheduled_date).to_set
    templates = @company.weekly_route_templates.where("effective_from <= ? AND (effective_until IS NULL OR effective_until >= ?)", @to, @from)
      .includes(:weekly_route_members).order(:id).to_a
    exceptions = @company.weekly_route_exceptions.where("scheduled_date <= ?", @to).to_a
    skipped = exceptions.select { |item| item.kind == "skip" && range.cover?(item.scheduled_date) }
      .map { |item| [ item.series_key, item.scheduled_date ] }.to_set
    stopped = exceptions.select { |item| item.kind == "stop" }.group_by(&:series_key)
      .transform_values { |items| items.map(&:scheduled_date).min }
    templates_by_day = templates.group_by(&:weekday)

    (@from..@to).each do |date|
      matching = Array(templates_by_day[date.cwday]).select do |template|
        RecurrenceRules.template_applicable?(template, date,
          skipped: skipped.include?([ template.series_key, date ]), stopped_from: stopped[template.series_key]) &&
          !actual_series_dates.include?([ template.series_key, date ])
      end
      template_for_schedule = matching.flat_map do |template|
        template.weekly_route_members.map { |member| [ member.delivery_schedule_id, template ] }
      end.to_h
      schedules.each do |schedule|
        next unless RecurrenceRules.schedule_applicable?(schedule, date)
        next if omissions.include?([ schedule.id, date ]) || realized_schedule_dates.include?([ schedule.id, date ])
        template = template_for_schedule[schedule.id]
        driver_id = template&.driver_id
        vehicle_id = template&.vehicle_id
        @occurrences << Occurrence.new(key: "schedule:#{schedule.id}:#{date.iso8601}", date: date,
          state: template ? :recurring : :unassigned, driver_id: driver_id,
          route_key: template && "weekly:#{template.series_key}:#{date.iso8601}", vehicle_id: vehicle_id,
          schedule_ids: [ schedule.id ], order_ids: [], visit_id: nil, customer_id: schedule.customer_id,
          customer_name: schedule.customer.name, customer_address: [ schedule.customer.address, schedule.customer.city ].join(", "),
          package_count: schedule.operation_kind == "visita_semanal" ? 0 : schedule.package_count,
          service_minutes: @company.routing_service_minutes,
          time_preference: schedule.time_preference, preferred_time: schedule.preferred_time,
          window_start: schedule.window_start, window_end: schedule.window_end)
      end
    end

    @occurrences = merge_compatible_projections(@occurrences)
    @routes = build_routes(runs, templates)
    @occurrences.sort_by! { |item| [ item.date, item.driver_id || 0, item.key ] }
  end

  def package_total(orders)
    return nil if orders.empty?
    return nil if orders.any? { |order| order.delivery_kind? && order.package_count.nil? }
    orders.sum { |order| order.package_count.to_i }
  end

  def merge_compatible_projections(items)
    items.group_by do |item|
      if item.state.in?(%i[unassigned recurring])
        [ item.date, item.state, item.route_key, item.customer_id, item.customer_address,
          item.time_preference, item.preferred_time, item.window_start, item.window_end ]
      else
        item.key
      end
    end.values.map do |group|
      next group.first if group.one?
      first = group.find { |item| item.order_ids.any? } || group.first
      counts = group.map(&:package_count)
      first.with(schedule_ids: group.flat_map(&:schedule_ids).uniq,
        order_ids: group.flat_map(&:order_ids).uniq,
        package_count: counts.all? ? counts.sum : nil,
        service_minutes: group.sum(&:service_minutes))
    end
  end

  def build_routes(runs, templates)
    @occurrences_by_route = @occurrences.group_by(&:route_key)
    templates_by_series = templates.group_by(&:series_key)
    actual = runs.map do |run|
      route_for(key: "run:#{run.id}", date: run.scheduled_date,
        state: run.published_for_follow_up? ? :published : :draft, driver_id: run.driver_id,
        vehicle_id: run.vehicle_id, departure: run.planning_departure || @company.routing_departure,
        finish_seconds: PlanningRules.known_finish_seconds(run))
    end
    projected = @occurrences.filter_map(&:route_key).grep(/\Aweekly:/).uniq.map do |key|
      series_key, date = key.delete_prefix("weekly:").split(":", 2)
      date = Date.iso8601(date)
      template = Array(templates_by_series[series_key]).find { |item| item.effective_from <= date && (item.effective_until.nil? || item.effective_until >= date) }
      route_for(key: key, date: date, state: :recurring,
        driver_id: template.driver_id, vehicle_id: template.vehicle_id,
        departure: template.planning_departure, finish_seconds: nil)
    end
    result = actual + projected
    by_date = result.group_by(&:date)
    result.map do |route|
      conflicts = route.conflicts.dup
      by_date.fetch(route.date).each do |peer|
        next if peer.key == route.key
        next if route.visit_count.zero? || peer.visit_count.zero?
        next unless PlanningRules.overlap?(first_departure: route.departure, first_finish: route.finish_seconds || route.minimum_finish_seconds,
          second_departure: peer.departure, second_finish: peer.finish_seconds || peer.minimum_finish_seconds,
          reload_seconds: @company.reload_minutes * 60)
        conflicts << :driver_departure_overlap if route.driver_id && peer.driver_id == route.driver_id
        conflicts << :vehicle_departure_overlap if route.vehicle_id && peer.vehicle_id == route.vehicle_id
      end
      route.with(conflicts: conflicts.uniq)
    end
  end

  def route_for(key:, date:, state:, driver_id:, vehicle_id:, departure:, finish_seconds:)
    items = Array(@occurrences_by_route[key])
    minimum_finish = PlanningRules.minimum_finish_seconds(departure: departure, service_minutes: items.sum(&:service_minutes))
    capacity = @vehicles[vehicle_id]&.package_capacity
    evaluation = PlanningRules.evaluate(package_counts: items.map(&:package_count), capacity: capacity,
      vehicle_unavailable: vehicle_id && (!@vehicles[vehicle_id]&.active? || @unavailable.include?([ vehicle_id, date ])),
      departure: departure, finish_seconds: finish_seconds || minimum_finish, work_period: @work_periods[[ driver_id, date.cwday ]],
      driver_inactive: driver_id && !@drivers[driver_id]&.active?,
      capacity_control: @company.vehicles_enabled? && @company.capacity_control_enabled?, work_schedule_control: @company.work_schedule_enabled?,
      work_schedule_configured: driver_id && @configured_driver_ids.include?(driver_id),
      vehicle_present: vehicle_id.present?, vehicle_required: @company.vehicles_enabled?)
    Route.new(key: key, date: date, state: state, driver_id: driver_id, vehicle_id: vehicle_id,
      departure: departure, finish_seconds: finish_seconds, minimum_finish_seconds: minimum_finish,
      visit_count: items.size, package_count: evaluation.package_count, capacity: capacity,
      available_packages: evaluation.available_packages, conflicts: evaluation.conflicts)
  end
end
