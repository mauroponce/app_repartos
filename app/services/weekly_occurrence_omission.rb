class WeeklyOccurrenceOmission
  STALE = "Esta parada cambió. Revisá la ruta antes de omitirla".freeze

  def self.omit!(company:, order_id:, date:, expected_order_revision:, expected_visit_id:, expected_run_id:, expected_run_revision:, expected_review_key:)
    company.with_lock do
      order = company.delivery_orders.find(order_id)
      run = order.visit&.delivery_run
      raise ArgumentError, STALE unless order.scheduled_date == date && order.delivery_schedule_id && order.pending? && order.editable?
      raise ArgumentError, STALE unless order.updated_at.iso8601(6) == expected_order_revision.to_s && order.visit_id.to_s == expected_visit_id.to_s
      raise ArgumentError, STALE unless run&.id.to_s == expected_run_id.to_s
      raise ArgumentError, STALE if run && (!run.draft? || run.updated_at.iso8601(6) != expected_run_revision.to_s ||
        RoutePublication.review_key(run) != expected_review_key.to_s || run.route_publication&.state.in?(%w[pending ready]))
      company.delivery_schedule_exceptions.find_or_create_by!(delivery_schedule: order.delivery_schedule, scheduled_date: date) { |row| row.reason = "omitted" }
      DeliveryOrderEditor.call(order: order, cancel: true)
      run.reload if run
      run.update!(status: :cancelled) if run&.draft? && run.visits.empty?
      { run_id: run&.id, run_revision: run&.updated_at&.iso8601(6), empty: run&.cancelled? || false }
    end
  end

  def self.recover!(company:, schedule_id:, date:)
    company.with_lock do
      schedule = company.delivery_schedules.find(schedule_id)
      raise ArgumentError, "La programación no corresponde a esta fecha" unless company.delivery_schedules.applicable_on(date).exists?(id: schedule.id)
      exception = company.delivery_schedule_exceptions.find_by!(delivery_schedule: schedule, scheduled_date: date)
      order = company.delivery_orders.find_by(delivery_schedule: schedule, scheduled_date: date)
      raise ArgumentError, "La obligación ya no admite cambios" if order && !(order.cancelled? && order.visit_id.nil? && company.delivery_status_events.where(delivery_order: order).where.not(to_status: %w[pending cancelled]).none?)
      exception.destroy!
      if order
        order.status = :pending
        order.save!(context: :recover_omission)
      else
        DeliveryOrderGenerator.call(company: company, date: date, schedule_ids: [ schedule.id ])
      end
    end
  end
end
