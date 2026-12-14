class QuickStopDay
  def self.call(company:, customer:, date:)
    orders = company.delivery_orders.where(customer: customer, scheduled_date: date).where.not(status: :cancelled).order(:id).limit(2).to_a
    return { state: "multiple" } if orders.size > 1
    if (order = orders.first)
      return { state: order.visit_id? || !order.editable? ? "assigned" : "existing",
        order_id: order.id, revision: order.updated_at.iso8601(6) }.merge(timing(order))
    end
    return { state: "cancelled" } if company.delivery_orders.where(customer: customer, scheduled_date: date, status: :cancelled).exists?

    schedules = company.delivery_schedules.applicable_on(date).where(customer: customer).order(:id).to_a
    omitted = company.delivery_schedule_exceptions.where(scheduled_date: date, delivery_schedule_id: schedules.map(&:id)).pluck(:delivery_schedule_id)
    schedules.reject! { |schedule| omitted.include?(schedule.id) }
    return { state: "multiple" } if schedules.size > 1
    if (schedule = schedules.first)
      return { state: "scheduled", schedule_id: schedule.id, revision: schedule.updated_at.iso8601(6) }.merge(timing(schedule))
    end
    { state: "new" }
  end

  def self.timing(record)
    { time_preference: record.time_preference,
      preferred_time: record.preferred_time&.strftime("%H:%M"),
      window_start: record.window_start&.strftime("%H:%M"),
      window_end: record.window_end&.strftime("%H:%M") }
  end
end
