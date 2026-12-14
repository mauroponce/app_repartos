class CustomerWeeklySettings
  KINDS = { "visit" => "visita_semanal", "fixed" => "pedido_semanal", "order" => nil }.freeze
  MODES = %w[none morning afternoon preferred window].freeze

  def self.form_data(customer:, date:, group_key: nil)
    schedules = customer.delivery_schedules.active.includes(:delivery_schedule_items).order(:id).to_a
    anchor = schedules.find { |row| row.group_key == group_key || row.id.to_s == group_key } || schedules.first
    members = anchor ? schedules.select { |row| anchor.group_key ? row.group_key == anchor.group_key : row.id == anchor.id } : []
    days = members.index_by { |row| row.weekday.to_s }.transform_values do |row|
      { "selected" => "1", "mode" => row.time_preference,
        "at" => row.preferred_time&.strftime("%H:%M"), "from" => row.window_start&.strftime("%H:%M"), "to" => row.window_end&.strftime("%H:%M") }
    end
    if customer.new_record?
      days[date.cwday.to_s] = { "selected" => "1", "mode" => "none" }
    end
    { "group_key" => anchor && (anchor.group_key || anchor.id.to_s), "kind" => anchor ? (anchor.operation_kind == "visita_semanal" ? "visit" : "fixed") : (customer.new_record? ? "visit" : "order"),
      "days" => days, "items" => anchor&.delivery_schedule_items&.map { |item| item.attributes.slice("product_id", "description", "quantity", "unit") } || [] }
  end

  def initialize(company:, customer:, data:)
    @company = company
    @customer = customer
    @data = data.to_h.deep_stringify_keys
  end

  def apply!
    kind = @data.fetch("kind", "visit")
    raise ArgumentError, "Elegí cómo trabajás con este cliente" unless KINDS.key?(kind)
    rules = normalized_rules(kind)
    items = normalized_items(kind)
    current = @customer.delivery_schedules.active.order(:id).find { |row| row.group_key == @data["group_key"] || row.id.to_s == @data["group_key"] }
    raise ArgumentError, "El grupo semanal cambió; volvé a abrir el cliente" if @data["group_key"].present? && current.nil?
    current ||= @customer.delivery_schedules.active.order(:id).first if @data["group_key"].blank?
    siblings = current ? DeliveryScheduleGroupEditor.members(company: @company, schedule: current).order(:id).to_a : []
    preserve_items = kind == "fixed" && current && item_signature(current.delivery_schedule_items) == item_signature(items)
    group_key = current&.group_key || SecureRandom.uuid
    siblings.each do |schedule|
      rule = rules.delete(schedule.weekday)
      if rule
        schedule.delivery_schedule_items.destroy_all if kind == "visit"
        schedule.update!(rule.merge(group_key: group_key, operation_kind: KINDS.fetch(kind), active: true, retired: false))
        replace_items!(schedule, items) unless preserve_items
      else
        schedule.update!(active: false, retired: true)
      end
    end
    rules.each do |day, rule|
      schedule = @company.delivery_schedules.create!(rule.merge(customer: @customer, weekday: day, starts_on: @company.local_date,
        group_key: group_key, operation_kind: KINDS.fetch(kind), active: true))
      replace_items!(schedule, items)
    end
  end

  private

  def normalized_rules(kind)
    return {} if kind == "order"
    source = @data.fetch("days", {})
    raise ArgumentError, "Elegí al menos un día de visita" unless source.is_a?(Hash)
    days = source.each_with_object({}) do |(number, fields), output|
      next unless fields.is_a?(Hash) && fields["selected"].to_s == "1"
      day = Integer(number, exception: false)
      raise ArgumentError, "Día de visita inválido" unless day&.in?(1..7)
      mode = fields.fetch("mode", "none")
      raise ArgumentError, "Preferencia horaria inválida" unless MODES.include?(mode)
      rule = { time_preference: mode, preferred_time: nil, window_start: nil, window_end: nil }
      case mode
      when "preferred"
        rule[:preferred_time] = clock!(fields["at"])
      when "window"
        rule[:window_start] = clock!(fields["from"])
        rule[:window_end] = clock!(fields["to"])
        raise ArgumentError, "La hora de inicio debe ser anterior a la de cierre" unless rule[:window_start] < rule[:window_end]
      end
      output[day] = rule
    end
    raise ArgumentError, "Elegí al menos un día de visita" if days.empty?
    days
  end

  def clock!(value)
    value = value.to_s
    raise ArgumentError, "Completá un horario válido" unless value.match?(/\A(?:[01]\d|2[0-3]):[0-5]\d\z/)
    value
  end

  def normalized_items(kind)
    return [] unless kind == "fixed"
    rows = @data.fetch("items", {})
    rows = rows.values if rows.is_a?(Hash)
    raise ArgumentError, "Agregá un producto para la entrega semanal" unless rows.is_a?(Array) && rows.any?
    rows.each_with_index.map do |row, position|
      raise ArgumentError, "Completá los productos habituales" unless row.is_a?(Hash)
      product = @company.products.active.find_by(id: row["product_id"]) if row["product_id"].present?
      raise ArgumentError, "El producto elegido no está disponible" if row["product_id"].present? && product.nil?
      description = row["description"].to_s.strip.presence || product&.name
      unit = row["unit"].presence || product&.unit
      quantity = BigDecimal(row["quantity"].to_s, exception: false)
      raise ArgumentError, "Completá producto, unidad y cantidad positiva" if description.blank? || !unit.in?(DeliveryUnits::CODES) || quantity.nil? || quantity <= 0
      raise ArgumentError, "La unidad no coincide con el producto" if product && unit != product.unit
      { product: product, description: description, unit: unit, quantity: quantity, position: position }
    end
  end

  def replace_items!(schedule, items)
    return if schedule.operation_kind == "visita_semanal" && schedule.delivery_schedule_items.empty?
    schedule.delivery_schedule_items.destroy_all
    items.each { |attributes| schedule.delivery_schedule_items.create!(attributes.merge(company: @company)) }
  end

  def item_signature(rows)
    rows.map { |item| [ item.is_a?(Hash) ? item[:product]&.id : item.product_id,
      item.is_a?(Hash) ? item[:description] : item.description,
      item.is_a?(Hash) ? item[:unit] : item.unit,
      item.is_a?(Hash) ? item[:quantity].to_d : item.quantity.to_d ] }
  end
end
