class OperationsBulkDispatch
  def self.call(user:, items:, target_run_id:, target_revision:, date:, reason:)
    raise ArgumentError, "La cuenta no puede gestionar entregas" unless user.reload.active? && user.manages_customers?
    raise ArgumentError, "Seleccioná entregas pendientes" if items.empty?
    raise ArgumentError, "Seleccioná una hoja destino" if target_run_id.blank?

    user.company.with_lock do
      target = user.company.delivery_runs.find(target_run_id)
      raise ArgumentError, "La hoja destino cambió; actualizá el planificador" unless target_revision.present? && target.updated_at.iso8601(6) == target_revision
      ids = items.map { |row| row.fetch(:id).to_s }
      raise ArgumentError, "La selección contiene entregas repetidas" unless ids.uniq.size == ids.size
      orders = user.company.delivery_orders.where(id: ids).includes(:visit).index_by { |order| order.id.to_s }
      raise ActiveRecord::RecordNotFound unless orders.size == ids.size
      items.each do |row|
        order = orders.fetch(row.fetch(:id).to_s)
        raise ArgumentError, "Una entrega cambió; actualizá el planificador" unless row[:revision].present? && row[:revision] == OperationsDispatch.revision(order)
      end
      items.each do |row|
        order = user.company.delivery_orders.find(row.fetch(:id))
        OperationsDispatch.call(user: user, order_id: order.id, target_run_id: target_run_id,
          date: date, revision: OperationsDispatch.revision(order), reason: reason)
      end
    end
  end
end
