class OperationsSnapshot
  attr_reader :company, :now, :date, :runs, :orders, :locations, :counts, :overdue, :changes

  def initialize(company:, now: Time.current, date: company.local_date)
    @company, @now, @date = company, now, date
    @runs = company.delivery_runs.where(scheduled_date: date).where.not(status: :cancelled)
      .includes(:company, :driver, :vehicle, :route_publication, :manual_route_calculation, :route_optimization_proposals, :delivery_run_driver_changes,
        visits: [ :customer, :delivery_schedule, :delivery_items, { delivery_orders: { delivery_order_items: :delivery_item } } ]).order(:id).to_a
    @orders = company.delivery_orders.where(scheduled_date: date).where.not(status: :cancelled)
      .includes(:customer, :rescheduled_order, { delivery_order_items: :delivery_item }, visit: [ :delivery_items, :delivery_orders, { delivery_run: :driver } ]).order(:id).to_a
    @applied_proposals = company.route_optimization_proposals.where(delivery_run_id: runs.map(&:id), status: "applied")
      .order(applied_at: :desc, id: :desc).to_a.group_by(&:delivery_run_id).transform_values(&:first)
    active_driver_ids = runs.select { |run| run.status.in?(%w[assigned in_progress]) && run.driver&.active? }.map(&:driver_id)
    @locations = company.driver_locations.joins(:user).includes(:user).where(users: { location_sharing_enabled: true })
      .where(sharing: true, user_id: active_driver_ids, captured_at: DriverLocation.retention.ago..).index_by(&:user_id)
    @locations = {} unless date == company.local_date
    delivery_orders = orders.select(&:delivery_kind?)
    visit_orders = orders.select(&:visit_kind?)
    attention = delivery_orders.select(&:needs_attention?)
    partial = attention.count { |order| order.fulfillment_result == "partial" }
    unknown = attention.count { |order| order.fulfillment_result == "unknown" }
    @counts = { pending: delivery_orders.count(&:pending?), completed: delivery_orders.count(&:completed?),
      partial: partial, failed: attention.size - partial - unknown, unknown: unknown,
      visit_pending: visit_orders.count(&:pending?), visit_completed: visit_orders.count(&:completed?),
      visit_needs_attention: visit_orders.count(&:needs_attention?) }
    @overdue = date == company.local_date ? orders.select { |order| order.pending? && deadline(order)&.<(now) } : []
    @changes = company.delivery_dispatch_changes.includes(:user, :delivery_order).order(id: :desc).limit(10)
  end

  def deadline(order)
    time = order.window_end
    return unless time
    zone.local(order.scheduled_date.year, order.scheduled_date.month, order.scheduled_date.day, time.hour, time.min, time.sec)
  end

  def preferred_limit(order)
    time = order.preferred_time
    return unless time
    zone.local(order.scheduled_date.year, order.scheduled_date.month, order.scheduled_date.day, time.hour, time.min, time.sec) + company.routing_preferred_tolerance.minutes
  end

  def visit_deadline(visit)
    limits = visit.delivery_orders.filter_map { |order| deadline(order) }
    return limits.min if limits.any?
    schedule = visit.delivery_schedule
    return unless schedule&.window_end
    time = schedule.window_end
    zone.local(date.year, date.month, date.day, time.hour, time.min, time.sec)
  end

  def preferred_exceeded
    @preferred_exceeded ||= date == company.local_date ? orders.select { |order| order.pending? && preferred_limit(order)&.<(now) } : []
  end

  def estimates(run)
    estimate_data(run).fetch("stops", [])
  end

  def applied_proposal(run)
    @applied_proposals[run.id]
  end

  def evaluation(run)
    @evaluations ||= {}
    @evaluations[run.id] ||= RouteComplianceEvaluation.new(run: run, proposal: applied_proposal(run), now: now, gps_data: estimate_data(run))
  end

  def visit_counts(run)
    visits = run.visits.to_a
    { total: visits.size, confirmed: visits.count { |visit| !visit.pending? },
      completed: visits.count(&:completed?), failed: visits.count { |visit| !visit.pending? && !visit.completed? },
      pending: visits.count(&:pending?), no_merchandise: visits.count { |visit| VisitOutcome.call(visit) == "no_merchandise" } }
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
    evaluation(run).state
  end

  def run_risk_explanation(run)
    evaluation(run).detail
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

  def news
    @news ||= company.delivery_status_events.where(occurred_at: date.in_time_zone(company.time_zone).beginning_of_day..date.in_time_zone(company.time_zone).end_of_day)
      .where.not(source: "baseline").includes(:user, :delivery_run, visit: :delivery_run, delivery_order: { visit: :delivery_run })
      .order(id: :desc).limit(30).to_a
  end

  def destination_runs
    company.delivery_runs.where(scheduled_date: [ date, company.local_date ].max.., status: %w[assigned in_progress])
      .joins(:driver).merge(User.active).includes(:driver).order(:scheduled_date, :id)
  end

  def closure_orders
    @closure_orders ||= orders.select { |order| OperationsClosureRescheduler.eligible?(order) }
  end

  def previous_closure_orders
    @previous_closure_orders ||= OperationsClosureRescheduler.previous_candidates(company: company, before: date)
  end

  private

  def zone
    ActiveSupport::TimeZone[company.time_zone]
  end

  def local_clock(time)
    time.in_time_zone(zone).strftime("%H:%M")
  end
end
