class WeeklyOccurrenceOmission
  def self.omit!(company:, order_id:, date:)
    company.with_lock do
      order = company.delivery_orders.find(order_id)
      raise ArgumentError, "La obligación no corresponde a esta fecha" unless order.scheduled_date == date && order.delivery_schedule_id
      raise ArgumentError, "La obligación ya no admite cambios" unless order.editable?
      company.delivery_schedule_exceptions.find_or_create_by!(delivery_schedule: order.delivery_schedule, scheduled_date: date) { |row| row.reason = "omitted" }
      DeliveryOrderEditor.call(order: order, cancel: true)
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
