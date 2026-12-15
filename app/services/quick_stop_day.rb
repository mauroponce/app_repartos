class QuickStopDay
  def self.call(company:, customer:, date:)
    orders = company.delivery_orders.where(customer: customer, scheduled_date: date).where.not(status: :cancelled).order(:id).limit(2).to_a
    return { state: "multiple" } if orders.size > 1
    if (order = orders.first)
      return { state: order.visit_id? || !order.editable? ? "assigned" : "existing",
        order_id: order.id, revision: order.updated_at.iso8601(6), items_revision: items_revision(order),
        operation_kind: order.operation_kind, package_count: order.package_count,
        notes: order.notes, items: items(order) }.merge(timing(order))
    end
    return { state: "cancelled" } if company.delivery_orders.where(customer: customer, scheduled_date: date, status: :cancelled).exists?

    schedules = company.delivery_schedules.applicable_on(date).where(customer: customer).order(:id).to_a
    omitted = company.delivery_schedule_exceptions.where(scheduled_date: date, delivery_schedule_id: schedules.map(&:id)).pluck(:delivery_schedule_id)
    schedules.reject! { |schedule| omitted.include?(schedule.id) }
    return { state: "multiple" } if schedules.size > 1
    if (schedule = schedules.first)
      return { state: "scheduled", schedule_id: schedule.id, revision: schedule.updated_at.iso8601(6), items_revision: items_revision(schedule),
        operation_kind: schedule.operation_kind == "visita_semanal" ? "visit" : "delivery",
        package_count: schedule.package_count, notes: schedule.notes,
        items: items(schedule) }.merge(timing(schedule))
    end
    { state: "new", items: [], operation_kind: "delivery", notes: nil }.merge(timing(customer, usual: true))
  end

  def self.items(record)
    collection = record.is_a?(DeliveryOrder) ? record.delivery_order_items : record.delivery_schedule_items
    collection.order(:position, :id).map { |item| { id: item.id, product_id: item.product_id,
      description: item.description, unit: item.unit, quantity: item.quantity.to_s("F").sub(/\.0+\z/, "") } }
  end

  def self.items_revision(record)
    Digest::SHA256.hexdigest(items(record).to_json)
  end

  def self.timing(record, usual: false)
    preferred = usual ? record.usual_preferred_time : record.preferred_time
    from = usual ? record.usual_window_start : record.window_start
    to = usual ? record.usual_window_end : record.window_end
    { time_preference: usual ? "none" : record.time_preference,
      preferred_time: preferred&.strftime("%H:%M"),
      window_start: from&.strftime("%H:%M"),
      window_end: to&.strftime("%H:%M") }.tap do |result|
      result[:time_preference] = from && to ? "window" : preferred ? "preferred" : "none" if usual
    end
  end
end
