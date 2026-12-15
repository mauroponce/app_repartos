class DeliveryOrderGenerator
  def self.call(company:, date:, schedule_ids: nil, return_orders: true)
    date = if date.is_a?(Time) || date.is_a?(ActiveSupport::TimeWithZone)
      date.in_time_zone(company.time_zone).to_date
    else
      Date.iso8601(date.to_s)
    end
    company.with_lock do
      DeliveryOrderBackfill.call(company: company, date: date) if schedule_ids.nil?
      historical = company.visits.joins(:delivery_run).where(delivery_runs: { scheduled_date: date }).where.not(delivery_schedule_id: nil).pluck(:delivery_schedule_id).to_set
      schedules = company.delivery_schedules.applicable_on(date).joins(:customer).merge(Customer.active)
      schedules = schedules.where(id: schedule_ids) if schedule_ids
      omitted = company.delivery_schedule_exceptions.where(scheduled_date: date).pluck(:delivery_schedule_id).to_set
      existing = company.delivery_orders.where(scheduled_date: date).where.not(delivery_schedule_id: nil).pluck(:delivery_schedule_id).to_set
      schedules.includes(:customer, :delivery_schedule_items).order(:id).each do |schedule|
        next unless RecurrenceRules.schedule_applicable?(schedule, date)
        next if omitted.include?(schedule.id) || historical.include?(schedule.id) || existing.include?(schedule.id)
        order = company.delivery_orders.new(customer: schedule.customer, delivery_schedule: schedule, scheduled_date: date,
          preferred_time: schedule.preferred_time, window_start: schedule.window_start, window_end: schedule.window_end, time_preference: schedule.time_preference, notes: schedule.notes, driver_profile: schedule.driver_profile,
          operation_kind: schedule.operation_kind == "visita_semanal" ? "visit" : "delivery",
          load_units: schedule.operation_kind == "visita_semanal" ? 0 : 1,
          package_count: schedule.operation_kind == "visita_semanal" ? 0 : schedule.package_count)
        schedule.delivery_schedule_items.each do |item|
          order.delivery_order_items.build(company: company, product_id: item.product_id, description: item.description, unit: item.unit,
            quantity: item.quantity, position: item.position, copying_schedule_snapshot: true)
        end
        order.save!
        existing.add(schedule.id)
      end
      return_orders ? company.delivery_orders.where(scheduled_date: date).where.not(delivery_schedule_id: nil).order(:id).to_a : nil
    end
  end
end
