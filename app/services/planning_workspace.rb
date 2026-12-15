class PlanningWorkspace
  include Rails.application.routes.url_helpers

  def initialize(snapshot:, drivers:, vehicles:, preparing:)
    @snapshot, @drivers, @vehicles, @preparing = snapshot, drivers, vehicles, preparing
    @company = snapshot.company
    @work = DriverRouteWork.new(snapshot: snapshot, driver: drivers.first || User.new)
    @work_periods = @company.driver_work_periods.where(weekday: snapshot.date.cwday).index_by(&:driver_id)
  end

  def as_json(*)
    planning_ids = @snapshot.planning_runs.map(&:id).to_set
    orders = @snapshot.orders.select { |order| order.pending? && (order.visit_id.nil? || planning_ids.include?(order.visit.delivery_run_id)) }
    { date: @snapshot.date.iso8601, today: @company.local_date.iso8601, preparing: @preparing,
      customersCount: @company.customers.active.count,
      drivers: @drivers.map { |driver| { id: driver.id.to_s, name: driver.name, color: driver.display_color, usualVehicleId: driver.usual_vehicle_id&.to_s,
        workPeriod: (period = @work_periods[driver.id]) && { start: period.starts_at_minute, finish: period.ends_at_minute } } },
      vehicles: @vehicles.map { |vehicle| { id: vehicle.id.to_s, name: vehicle.label, packageCapacity: vehicle.package_capacity } },
      capacityControl: @company.vehicles_enabled? && @company.capacity_control_enabled?,
      workScheduleControl: @company.work_schedule_enabled?, reloadMinutes: @company.reload_minutes,
      serviceMinutes: @company.routing_service_minutes,
      depot: (@company.depot_latitude && @company.depot_longitude ? { latitude: @company.depot_latitude.to_f, longitude: @company.depot_longitude.to_f } : nil),
      defaults: { departure: @company.routing_departure, origin: @company.depot_latitude && @company.depot_longitude ? "company" : "open", returnToDepot: @company.routing_return_to_depot },
      workday: @company.routing_workday_minutes, orders: orders.map { |order| order_data(order) },
      omitted: @company.delivery_schedule_exceptions.where(scheduled_date: @snapshot.date).includes(delivery_schedule: :customer).map { |exception|
        { scheduleId: exception.delivery_schedule_id.to_s, name: exception.delivery_schedule.customer.name,
          recoverUrl: daily_planning_recover_weekly_occurrence_path(schedule_id: exception.delivery_schedule_id) }
      },
      runs: @snapshot.runs.map { |run| run_data(run) } }
  end

  private

  def order_data(order)
    customer = order.customer
    issue = @work.location_issue(order)
    { id: order.id.to_s, revision: order.updated_at.iso8601(6), runId: order.visit&.delivery_run_id&.to_s, visitId: order.visit_id&.to_s,
      scheduleId: order.delivery_schedule_id&.to_s,
      key: order.planning_key.to_json, kind: order.operation_kind, name: order.customer_name, address: order.customer_address,
      city: customer.city, time: ApplicationController.helpers.schedule_time(order), packageCount: order.package_count, serviceMinutes: order.service_minutes,
      timePreference: order.time_preference, preferredTime: order.preferred_time&.strftime("%H:%M"),
      windowStart: order.window_start&.strftime("%H:%M"), windowEnd: order.window_end&.strftime("%H:%M"),
      timeGroup: order.time_preference.in?(%w[morning afternoon]) ? order.time_preference : (time = order.preferred_time || order.window_start) ? (time.hour < 12 ? "morning" : "afternoon") : "unknown",
      items: order.delivery_order_items.map { |item| { description: item.description, quantity: item.quantity.to_f, unit: item.unit } },
      profile: order.driver_profile&.name, driverId: order.driver_profile&.user_id&.to_s,
      profileId: order.driver_profile_id&.to_s,
      issue: issue, issueKind: issue ? (issue.start_with?("La dirección") ? "history" : customer.routing_location? ? "coverage" : "missing") : nil,
      latitude: issue ? nil : customer.latitude.to_f, longitude: issue ? nil : customer.longitude.to_f,
      customerId: customer.id.to_s, customerRevision: customer.updated_at.iso8601(6),
      customerLatitude: customer.latitude&.to_f, customerLongitude: customer.longitude&.to_f,
      customerUrl: edit_customer_path(customer, planning_date: @snapshot.date), orderUrl: delivery_order_path(order) }
  end

  def run_data(run)
    orders = run.visits.flat_map { |visit| visit.delivery_orders.map { |order| order.id.to_s } }
    next_occurrence = next_weekly_occurrence(run)
    planning = !run.published_for_follow_up?
    proposal = run.route_optimization_proposals.max_by(&:id) if planning
    readiness = RouteOptimization::Readiness.new(run: run, proposal: proposal)
    calculation = run.manual_route_calculation if planning
    { id: run.id.to_s, name: run.name, nameAuto: run.name_auto?, generationKey: run.generation_key,
      driverId: run.driver_id&.to_s, driverName: run.driver&.name,
      weekly: run.weekly_route_template_id.present?, weeklyAuto: run.weekly_route_auto,
      weeklyEffectiveFrom: run.weekly_route_template&.effective_from&.iso8601,
      weeklyEffectiveUntil: run.weekly_route_template&.effective_until&.iso8601,
      weeklyTemplateRevision: run.weekly_route_template&.updated_at&.iso8601(6),
      nextWeeklyDate: next_occurrence&.fetch(:date)&.iso8601,
      nextWeeklyUrl: next_occurrence&.fetch(:url), nextWeeklyPublished: next_occurrence&.fetch(:published),
      weeklyWarning: run.weekly_route_warning,
      vehicleId: run.vehicle_id&.to_s, departure: run.planning_departure || @company.routing_departure,
      origin: run.routing_origin == "open" || @company.depot_latitude.nil? ? "open" : "company", returnToDepot: run.effective_return_to_depot,
      revision: run.updated_at.iso8601(6), orderIds: orders, stopIds: run.visits.map { |visit| visit.id.to_s }, stopCount: run.visits.size,
      editable: run.draft? && run.editable?, published: run.published_for_follow_up?, status: run.status,
      publication: run.route_publication&.state, publicationError: run.route_publication&.error_message,
      reviewKey: planning && run.editable? ? RoutePublication.review_key(run) : nil,
      calculation: calculation && { state: calculation.state, error: calculation.error_message, current: calculation.current_for?(run),
        result: calculation.current_for?(run) ? calculation.result : nil, risk: calculation.risk_message_for(run) },
      proposal: proposal && { id: proposal.id, status: proposal.expires_at <= Time.current && proposal.status.in?(%w[queued processing ready]) ? "expired" : proposal.status, expiresAt: proposal.expires_at.iso8601,
        current: readiness.current?, fingerprint: proposal.fingerprint, message: readiness.message,
        state: readiness.state, error: proposal.error_message, result: readiness.current? ? proposal.result : nil },
      url: delivery_run_path(run), loadUrl: load_plan_delivery_run_path(run), printUrl: print_sheet_delivery_run_path(run), followUrl: operations_path(date: @snapshot.date, run_id: run.id),
      calculateUrl: daily_planning_calculate_path(run_id: run.id), optimizeUrl: daily_planning_optimize_path(run_id: run.id),
      publishUrl: daily_planning_publish_path(run_id: run.id),
      removeDraftUrl: daily_planning_remove_weekly_draft_path(run_id: run.id),
      stopWeeklyUrl: daily_planning_stop_weekly_route_path(run_id: run.id) }
  end

  def next_weekly_occurrence(run)
    template = run.weekly_route_template
    return unless template
    key = [ template.series_key, run.scheduled_date ]
    @next_weekly_cache ||= {}
    return @next_weekly_cache[key] if @next_weekly_cache.key?(key)

    first = run.scheduled_date + 7.days
    last = first + 51.weeks
    versions = @company.weekly_route_templates.where(series_key: template.series_key)
      .where("effective_from <= ? AND (effective_until IS NULL OR effective_until >= ?)", last, first)
      .includes(:weekly_route_members).order(:effective_from).to_a
    ids = versions.flat_map { |version| version.weekly_route_members.map(&:delivery_schedule_id) }.uniq
    schedules = @company.delivery_schedules.active.joins(:customer).merge(Customer.active).where(id: ids).index_by(&:id)
    existing_runs = @company.delivery_runs.joins(:weekly_route_template)
      .where(weekly_route_templates: { series_key: template.series_key }, scheduled_date: first..last)
      .where.not(status: :cancelled).includes(:route_publication).order(:id).to_a.index_by(&:scheduled_date)

    exceptions = @company.weekly_route_exceptions.where(series_key: template.series_key, scheduled_date: ..last).to_a
    stop_date = exceptions.select { |row| row.kind == "stop" }.map(&:scheduled_date).min
    skips = exceptions.select { |row| row.kind == "skip" }.map(&:scheduled_date).to_set
    omissions = @company.delivery_schedule_exceptions.where(delivery_schedule_id: schedules.keys, scheduled_date: first..last)
      .pluck(:delivery_schedule_id, :scheduled_date).to_set
    orders = @company.delivery_orders.where(delivery_schedule_id: schedules.keys, scheduled_date: first..last)
      .pluck(:delivery_schedule_id, :scheduled_date, :status, :visit_id).index_by { |schedule_id, date, _status, _visit_id| [ schedule_id, date ] }

    dates = (0...52).map { |week| first + week.weeks }
    dates = dates.take_while { |date| date < stop_date } if stop_date
    result = nil
    dates.each do |date|
      next if skips.include?(date)
      version = versions.reverse.find { |row| row.effective_from <= date && (row.effective_until.nil? || row.effective_until >= date) }
      next unless version
      if (existing = existing_runs[date])
        published = existing.published_for_follow_up?
        result = { date: date, url: published ? operations_path(date: date, run_id: existing.id) : daily_planning_path(date: date, run_id: existing.id), published: published }
        break
      end
      available = version.weekly_route_members.any? do |member|
        schedule = schedules[member.delivery_schedule_id]
        next false unless schedule && schedule.weekday == date.cwday && schedule.starts_on <= date && (schedule.ends_on.nil? || schedule.ends_on >= date)
        next false if omissions.include?([ schedule.id, date ])
        order = orders[[ schedule.id, date ]]
        order.nil? || order[2] == "pending" && order[3].nil?
      end
      if available
        result = { date: date, url: daily_planning_path(date: date), published: false }
        break
      end
    end
    @next_weekly_cache[key] = result
  end
end
