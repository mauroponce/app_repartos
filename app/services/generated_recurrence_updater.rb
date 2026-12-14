class GeneratedRecurrenceUpdater
  def self.template_revision(company:, schedule:)
    members = DeliveryScheduleGroupEditor.members(company: company, schedule: schedule).includes(:delivery_schedule_items).order(:id)
    Digest::SHA256.hexdigest(members.map { |row| [ row.attributes, row.delivery_schedule_items.sort_by(&:id).map(&:attributes) ] }.to_json)
  end

  def self.order_revision(order)
    items = order.delivery_order_items.sort_by(&:id).map(&:attributes)
    Digest::SHA256.hexdigest([ order.attributes, items ].to_json)
  end

  def self.call(company:, schedule:, schedule_revision:, orders:)
    company.with_lock do
      schedule = company.delivery_schedules.find(schedule.id)
      raise ArgumentError, "La programación cambió; revisá las ocurrencias de nuevo" unless template_revision(company: company, schedule: schedule) == schedule_revision
      ids = orders.keys.map(&:to_s).uniq
      raise ArgumentError, "Seleccioná al menos una ocurrencia" if ids.empty? || ids.size > 50
      members = DeliveryScheduleGroupEditor.members(company: company, schedule: schedule).pluck(:id)
      found = company.delivery_orders.where(id: ids, delivery_schedule_id: members).includes(:delivery_schedule, :delivery_order_items).index_by { |order| order.id.to_s }
      raise ArgumentError, "Una ocurrencia ya no pertenece a esta programación" unless found.size == ids.size
      selected = ids.map { |id| found.fetch(id) }
      selected.each do |order|
        raise ArgumentError, "La ocurrencia cambió; revisá la lista de nuevo" unless order_revision(order) == orders.fetch(order.id.to_s).to_s
        raise ArgumentError, "Solo se actualizan ocurrencias futuras, pendientes y sin hoja" unless order.scheduled_date > company.local_date && order.pending? && order.visit_id.nil? && order.editable?
      end
      selected.each { |order| apply_template(order) }
      selected.size
    end
  end

  def self.apply_template(order)
    schedule = order.delivery_schedule
    expected_kind = schedule.operation_kind == "visita_semanal" ? "visit" : "delivery"
    raise ArgumentError, "El tipo de trabajo cambió; revisá esta ocurrencia manualmente" unless order.operation_kind == expected_kind
    template_items = schedule.delivery_schedule_items.order(:position, :id).to_a
    raise ArgumentError, "La programación no tiene productos" if expected_kind == "delivery" && template_items.empty?
    existing = order.delivery_order_items.order(:position, :id).to_a
    template_items.each_with_index do |source, index|
      item = existing[index]
      values = source.attributes.slice("product_id", "description", "unit", "quantity", "position")
      if item && [ item.product_id, item.description, item.unit ] == [ source.product_id, source.description, source.unit ]
        item.update!(quantity: source.quantity, position: source.position)
      else
        item&.destroy!
        order.delivery_order_items.create!(values.merge(company: order.company)) { |row| row.copying_schedule_snapshot = true }
      end
    end
    existing.drop(template_items.size).each(&:destroy!)
    order.update!(preferred_time: schedule.preferred_time, window_start: schedule.window_start, time_preference: schedule.time_preference,
      window_end: schedule.window_end, notes: schedule.notes, driver_profile: schedule.driver_profile)
  end
  private_class_method :apply_template
end
