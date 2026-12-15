class DeliveryOrderRescheduler
  def self.call(company:, order_id:, date:, recovery_incident: nil, package_count: nil, package_count_known: false)
    company.with_lock do
      original = company.delivery_orders.find(order_id)
      date = Date.iso8601(date.to_s)
      if (existing = original.rescheduled_order)
        raise ArgumentError, "La entrega ya fue reprogramada para otra fecha" unless existing.scheduled_date == date
        return existing
      end
      raise ArgumentError, "La entrega no tiene faltantes conocidos para reprogramar" unless original.reschedulable?

      replacement = company.delivery_orders.new(original.attributes.slice("customer_id", "customer_name", "customer_address", "preferred_time", "window_start", "window_end", "time_preference", "notes"))
      replacement.assign_attributes(scheduled_date: date, rescheduled_from: original, recovery_incident: recovery_incident,
        operation_kind: original.operation_kind, load_units: original.visit_kind? ? 0 : original.load_units,
        package_count: original.visit_kind? ? 0 : (package_count_known ? package_count : (package_count || original.package_count)))
      original.delivery_order_items.includes(:delivery_item).each do |item|
        remaining = item.remaining_quantity
        next unless remaining.positive?
        replacement.delivery_order_items.build(item.attributes.slice("product_id", "description", "unit", "position").merge(
          company: company, quantity: remaining, copying_schedule_snapshot: true))
      end
      replacement.save!
      replacement
    end
  end
end
