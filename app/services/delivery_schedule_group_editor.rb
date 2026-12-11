class DeliveryScheduleGroupEditor
  def self.call(company:, schedule:, attributes:, weekdays:)
    company.with_lock do
      schedule = company.delivery_schedules.find(schedule.id)
      days = Array(weekdays).reject(&:blank?).map(&:to_i).uniq.sort
      raise ArgumentError, "Elegí al menos un día" if days.empty? || days.any? { |day| !day.in?(1..7) }
      group_key = schedule.group_key || SecureRandom.uuid
      siblings = company.delivery_schedules.where(group_key: group_key).order(:id).to_a
      siblings = [ schedule ] if siblings.empty?
      raise ArgumentError, "La programación pertenece a otro cliente" unless siblings.all? { |row| row.customer_id == schedule.customer_id }
      attrs = attributes.except(:weekday, :delivery_schedule_items_attributes)
      raise ArgumentError, "La programación finalizada conserva su estado" if siblings.any?(&:finished_at?)
      active = attrs.key?(:active) ? ActiveModel::Type::Boolean.new.cast(attrs[:active]) : siblings.any? { |row| !row.retired? && row.active? }
      schedule.assign_attributes(attrs.merge(group_key: group_key, retired: !days.include?(schedule.weekday), active: days.include?(schedule.weekday) && active))
      schedule.assign_attributes(delivery_schedule_items_attributes: attributes[:delivery_schedule_items_attributes]) if attributes[:delivery_schedule_items_attributes]
      schedule.save!
      item_data = schedule.delivery_schedule_items.reload.map { |item| item.attributes.slice("product_id", "description", "unit", "quantity", "position") }
      siblings.reject { |row| row.id == schedule.id }.each do |row|
        row.update!(attrs.merge(retired: !days.include?(row.weekday), active: days.include?(row.weekday) && active))
        row.delivery_schedule_items.destroy_all
        item_data.each { |item| row.delivery_schedule_items.create!(item.merge(company: company)) }
      end
      (days - siblings.map(&:weekday)).each do |day|
        row = company.delivery_schedules.create!(attrs.merge(customer: schedule.customer, group_key: group_key,
          weekday: day, active: active))
        item_data.each { |item| row.delivery_schedule_items.create!(item.merge(company: company)) }
      end
      schedule
    end
  end

  def self.members(company:, schedule:)
    schedule.group_key ? company.delivery_schedules.where(group_key: schedule.group_key, customer_id: schedule.customer_id) : company.delivery_schedules.where(id: schedule.id)
  end
end
