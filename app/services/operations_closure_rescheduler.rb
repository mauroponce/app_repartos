class OperationsClosureRescheduler
  MAX_SELECTION = 100

  def self.eligible?(order)
    return false if order.rescheduled_order
    return true if order.reschedulable?
    order.pending? && (!order.visit || (order.visit.plannable? && order.visit.delivery_run.dispatchable?))
  end

  def self.previous_candidates(company:, before:, limit: MAX_SELECTION + 1)
    company.delivery_orders.where("delivery_orders.scheduled_date < ?", before).where(status: %w[pending needs_attention]).where.missing(:rescheduled_order)
      .includes(:customer, :rescheduled_order, { delivery_order_items: :delivery_item }, visit: [ :delivery_items, :delivery_orders, { delivery_run: :driver } ])
      .order(scheduled_date: :desc, id: :desc).limit(limit).select { |order| eligible?(order) }
  end

  def self.call(user:, items:, date:, reason:)
    user.company.with_lock do
      user.reload
      raise ArgumentError, "No tenés permiso para reprogramar" unless user.active? && user.manages_customers?
      raise ArgumentError, "Seleccioná al menos una entrega" if items.empty?
      raise ArgumentError, "Seleccioná hasta 100 entregas" if items.size > MAX_SELECTION
      date = Date.iso8601(date.to_s)
      raise ArgumentError, "Elegí una fecha futura" unless date > user.company.local_date
      reason = reason.to_s.strip
      raise ArgumentError, "Indicá un motivo de hasta 500 caracteres" if reason.blank? || reason.length > 500
      ids = items.map { |row| row.fetch(:id).to_s }
      raise ArgumentError, "Hay entregas repetidas" unless ids.uniq.size == ids.size
      orders = user.company.delivery_orders.where(id: ids).includes(:visit, :rescheduled_order).index_by { |order| order.id.to_s }
      raise ActiveRecord::RecordNotFound unless orders.size == ids.size
      items.each do |row|
        order = orders.fetch(row.fetch(:id).to_s)
        raise ArgumentError, "Una entrega cambió; actualizá el cierre" unless row[:revision] == OperationsDispatch.revision(order)
        next if eligible?(order) && date > order.scheduled_date
        raise ArgumentError, "La entrega ##{order.id} no admite reprogramación sin revisar su resultado"
      end
      items.map do |row|
        order = orders.fetch(row.fetch(:id).to_s)
        if order.reschedulable?
          retry_order = DeliveryOrderRescheduler.call(company: user.company, order_id: order.id, date: date)
          user.company.delivery_dispatch_changes.create!(user: user, delivery_order: order, reason: reason,
            before_data: { date: order.scheduled_date.iso8601, visit_id: order.visit_id, status: order.status,
              fulfillment: order.fulfillment_result },
            after_data: { date: retry_order.scheduled_date.iso8601, retry_order_id: retry_order.id,
              rescheduled_from_id: order.id, status: retry_order.status })
          retry_order
        else
          OperationsDispatch.call(user: user, order_id: order.id, target_run_id: nil, date: date,
            revision: OperationsDispatch.revision(order), reason: reason)
        end
      end
    end
  end
end
