class QuickStopCreator
  class DuplicateCustomer < ArgumentError
    attr_reader :customer
    def initialize(customer)
      @customer = customer
      super("Encontramos un cliente parecido. Elegí el cliente existente o corregí sus datos antes de guardar.")
    end
  end

  def self.call(user:, operation_id:, attributes:)
    values = attributes.deep_symbolize_keys
    WorkflowCommands.call(user: user, operation_id: operation_id, payload: { action: "quick_stop", values: values }) do
      raise WorkflowCommands::Forbidden unless user.manages_customers?
      new(user, values).create
    end
  end

  def initialize(user, values)
    @user, @company, @values = user, user.company, values
  end

  def create
    date = Date.iso8601(@values.fetch(:scheduled_date).to_s)
    raise ArgumentError, "Elegí hoy o una fecha futura" if date < @company.local_date
    kind = @values.fetch(:operation_kind).to_s
    raise ArgumentError, "Elegí entrega o visita" unless kind.in?(%w[delivery visit])
    if kind == "delivery" && @company.vehicles_enabled? && @company.capacity_control_enabled?
      raise ArgumentError, "Ingresá los paquetes físicos de la entrega" unless package_count&.positive?
    end
    customer = resolve_customer
    return create_from_customers(customer, kind, date) if @values[:source] == "customers"
    recurring = ActiveModel::Type::Boolean.new.cast(@values[:recurring])
    schedules = recurring ? create_schedules(customer, kind, date) : []
    date = first_occurrence(date, schedules) if recurring
    schedule = schedules.find { |row| row.weekday == date.cwday }
    order = create_order(customer, kind, date, schedule)
    run = assign(order, date)
    { customer_id: customer.id, order_id: order.id, run_id: run&.id, run_revision: run&.reload&.updated_at&.iso8601(6), scheduled_date: date.iso8601, schedule_ids: schedules.map(&:id) }
  end

  def self.duplicate_candidates(company:, attributes:)
    values = attributes.symbolize_keys
    code = values[:external_code].to_s.strip
    identity = [ values[:name], values[:address], values[:city] ].map { |item| Geocoding::Address.fold(item.to_s) }.join("|")
    scope = company.customers
    matches = []
    matches.concat(scope.where(external_code: code).limit(5).to_a) if code.present?
    matches.concat(scope.where(import_identity_key: identity).limit(5).to_a) if identity.split("|").all?(&:present?)
    if values[:name].present? && values[:address].present? && values[:city].present?
      matches.concat(scope.where("name ILIKE ?", values[:name].to_s.strip).limit(30).select { |row|
        [ row.name, row.address, row.city ].map { |item| Geocoding::Address.fold(item.to_s) }.join("|") == identity
      })
    end
    matches.uniq(&:id).first(5)
  end

  private

  def create_from_customers(customer, kind, date)
    raise ArgumentError, "Esta carga se guarda sin ruta ni repetición semanal" if ActiveModel::Type::Boolean.new.cast(@values[:recurring]) || @values[:destination].to_s.in?(%w[new]) || @values[:destination].to_s.match?(/\A\d+\z/)
    day = QuickStopDay.call(company: @company, customer: customer, date: date)
    case day[:state]
    when "assigned", "multiple", "cancelled"
      raise ArgumentError, "Este cliente ya tiene una parada asignada, cancelada o más de una parada ese día. Revisala en Planificar rutas."
    when "existing"
      check_day_revision!(day, :existing_order_id)
      order = @company.delivery_orders.find(day.fetch(:order_id))
      update_day_order(order, kind)
    when "scheduled"
      check_day_revision!(day, :existing_schedule_id)
      order = DeliveryOrderGenerator.call(company: @company, date: date, schedule_ids: [ day.fetch(:schedule_id) ]).find { |row| row.delivery_schedule_id == day[:schedule_id] }
      raise ArgumentError, "La programación de este día cambió; revisá la fecha nuevamente" unless order
      update_day_order(order, kind, source_schedule: order.delivery_schedule)
    else
      raise ArgumentError, "La fecha cambió; revisá la parada nuevamente" if @values[:existing_order_id].present? || @values[:existing_schedule_id].present?
      order = create_order(customer, kind, date, nil)
    end
    { customer_id: customer.id, order_id: order.id, run_id: nil, scheduled_date: date.iso8601, updated: day[:state] != "new" }
  end

  def check_day_revision!(day, id_key)
    expected = id_key == :existing_order_id ? day[:order_id] : day[:schedule_id]
    raise ArgumentError, "La parada de este día cambió; revisala antes de guardar" unless @values[id_key].to_s == expected.to_s &&
      @values[:existing_revision].to_s == day[:revision] && @values[:existing_items_revision].to_s == day[:items_revision]
  end

  def update_day_order(order, kind, source_schedule: nil)
    order_items = order.delivery_order_items.to_a
    source_items = source_schedule ? source_schedule.delivery_schedule_items.to_a : order_items
    source_to_order = source_items.zip(order_items).to_h { |source, item| [ source.id.to_s, item ] }
    existing = order_items.index_by { |item| item.id.to_s }
    if kind == "visit" && existing.any? && @values[:clear_merchandise_confirmed].to_s != "1"
      raise ArgumentError, "Confirmá que querés retirar la mercadería de esta fecha"
    end
    attributes = { operation_kind: kind, load_units: kind == "visit" ? 0 : 1,
      package_count: @values.key?(:package_count) ? package_count_for(kind) : (kind == "visit" ? 0 : order.package_count),
      time_preference: time_preference, preferred_time: @values[:preferred_time].presence,
      window_start: @values[:window_start].presence, window_end: @values[:window_end].presence,
      notes: @values[:notes], delivery_order_items_attributes: [] }
    if kind == "delivery"
      rows = Array(@values[:items]).reject { |item| item[:product_id].blank? && item[:description].blank? }
      raise ArgumentError, "Agregá al menos un producto o ítem manual" if rows.empty? || rows.size > 30
      present_ids = rows.filter_map { |row| row[:id].to_s if row[:id].present? }
      removed_ids = Array(@values[:removed_item_ids]).map(&:to_s).reject(&:blank?)
      raise ArgumentError, "Los productos de esta parada cambiaron; volvé a abrirla" unless
        (source_to_order.keys - present_ids).sort == removed_ids.sort
      seen = []
      rows.each_with_index do |row, index|
        item = source_to_order[row[:id].to_s] if row[:id].present?
        raise ArgumentError, "Los productos de esta parada cambiaron; volvé a abrirla" if row[:id].present? && !item
        raise ArgumentError, "Un producto figura dos veces" if item && seen.include?(item.id)
        seen << item.id if item
        previous = item || order_items[index]
        product = @company.products.find(row[:product_id]) if row[:product_id].present?
        raise ArgumentError, "El producto elegido ya no está disponible" if product && !product.active? && previous&.product_id != product.id
        description = previous&.product_id == product&.id ? row[:description] : product&.name || row[:description]
        attributes[:delivery_order_items_attributes] << { id: item&.id, product_id: product&.id, description: description,
          unit: row[:unit].presence || product&.unit, quantity: row[:quantity], position: index }
      end
      (existing.keys - seen.map(&:to_s)).each { |id| attributes[:delivery_order_items_attributes] << { id: id, _destroy: "1" } }
    else
      existing.each_key { |id| attributes[:delivery_order_items_attributes] << { id: id, _destroy: "1" } }
    end
    DeliveryOrderEditor.call(order: order, attributes: attributes)
  end

  def resolve_customer
    if @values[:customer_id].present?
      customer = @company.customers.find(@values[:customer_id])
      raise ArgumentError, "El cliente está inactivo. Reactivalo desde Clientes antes de agregar una parada." unless customer.active?
      return customer
    end
    fields = @values.fetch(:customer, {}).slice(:name, :address, :city, :phone, :contact, :external_code, :notes)
    duplicate = self.class.duplicate_candidates(company: @company, attributes: fields).first
    raise DuplicateCustomer, duplicate if duplicate
    customer = @company.customers.new(fields)
    latitude, longitude = @values.dig(:customer, :latitude), @values.dig(:customer, :longitude)
    if ActiveModel::Type::Boolean.new.cast(@values.dig(:customer, :location_confirmed)) &&
        Geocoding::Address.valid_point?(latitude, longitude, country: "Argentina") &&
        Geocoding::ProvinceBoundary.contains?(@company.province, latitude, longitude)
      customer.assign_attributes(latitude: latitude, longitude: longitude, location_confirmed: true)
    else
      customer.location_verification = "pending"
    end
    customer.save!(context: :geocoded)
    customer
  end

  def create_schedules(customer, kind, date)
    weekdays = Array(@values[:weekdays]).reject(&:blank?).map(&:to_i).uniq.sort
    raise ArgumentError, "Elegí al menos un día semanal" if weekdays.empty? || weekdays.any? { |day| !day.in?(1..7) }
    starts_on = Date.iso8601((@values[:starts_on].presence || date).to_s)
    ends_on = Date.iso8601(@values[:ends_on].to_s) if @values[:ends_on].present?
    raise ArgumentError, "La fecha final es anterior al inicio de la programación" if ends_on && ends_on < starts_on
    first_date = (0..6).map { |offset| [ date, starts_on ].max + offset }.find { |candidate| weekdays.include?(candidate.cwday) }
    raise ArgumentError, "La fecha final es anterior a la primera entrega: #{I18n.l(first_date)}" if ends_on && first_date > ends_on
    group_key = SecureRandom.uuid
    weekdays.map do |weekday|
      schedule = @company.delivery_schedules.new(customer: customer, group_key: group_key, weekday: weekday,
        starts_on: starts_on, ends_on: ends_on, operation_kind: kind == "visit" ? "visita_semanal" : "pedido_semanal",
        package_count: package_count_for(kind),
        time_preference: time_preference, preferred_time: @values[:preferred_time].presence, window_start: @values[:window_start].presence,
        window_end: @values[:window_end].presence, notes: @values[:notes])
      build_items(schedule.delivery_schedule_items, kind)
      schedule.save!
      schedule
    end
  end

  def first_occurrence(date, schedules)
    start = [ date, schedules.first.starts_on ].max
    (0..6).map { |offset| start + offset }.find { |candidate| schedules.any? { |schedule| schedule.weekday == candidate.cwday } }
  end

  def create_order(customer, kind, date, schedule)
    order = @company.delivery_orders.new(customer: customer, delivery_schedule: schedule, scheduled_date: date,
      operation_kind: kind, load_units: kind == "visit" ? 0 : 1, package_count: package_count_for(kind), time_preference: time_preference, preferred_time: @values[:preferred_time].presence, window_start: @values[:window_start].presence,
      window_end: @values[:window_end].presence, notes: @values[:notes])
    build_items(order.delivery_order_items, kind)
    order.save!
    order
  end

  def build_items(collection, kind)
    return if kind == "visit"
    rows = Array(@values[:items]).reject { |item| item[:product_id].blank? && item[:description].blank? }
    raise ArgumentError, "Agregá al menos un producto o ítem manual" if rows.empty? || rows.size > 30
    rows.each_with_index do |row, index|
      product = @company.products.active.find(row[:product_id]) if row[:product_id].present?
      attributes = { company: @company, product: product, description: product&.name || row[:description],
        unit: row[:unit].presence || product&.unit, quantity: row[:quantity], position: index }
      attributes[:copying_schedule_snapshot] = true if collection.proxy_association.owner.is_a?(DeliveryOrder)
      collection.build(attributes)
    end
  end

  def time_preference
    return @values[:time_preference] if @values[:time_preference].present?

    if @values[:window_start].present? || @values[:window_end].present?
      "window"
    elsif @values[:preferred_time].present?
      "preferred"
    else
      "none"
    end
  end

  def package_count
    value = @values[:package_count].to_s
    return nil if value.blank?
    number = Integer(value, exception: false)
    raise ArgumentError, "Ingresá una cantidad de paquetes válida" unless number&.between?(1, 999_999)
    number
  end

  def package_count_for(kind)
    kind == "visit" ? 0 : package_count
  end

  def assign(order, date)
    destination = @values[:destination].to_s
    return nil if destination.blank? || destination == "unassigned"
    run = if destination == "new"
      @company.delivery_runs.new(name: "#{order.customer.city} · Sin repartidor · #{date.strftime('%d/%m/%Y')}", scheduled_date: date, status: :draft)
    else
      @company.delivery_runs.find(destination).tap do |existing|
        raise ArgumentError, "La hoja cambió; actualizá la planificación" unless existing.draft? && existing.scheduled_date == date && existing.updated_at.iso8601(6) == @values[:run_revision]
      end
    end
    DeliveryRunPlanner.call(company: @company, delivery_run: run, order_ids: [ order.id ])
  end
end
