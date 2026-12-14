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
    customer = resolve_customer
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
      operation_kind: kind, load_units: kind == "visit" ? 0 : 1, time_preference: time_preference, preferred_time: @values[:preferred_time].presence, window_start: @values[:window_start].presence,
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
        unit: product&.unit || row[:unit], quantity: row[:quantity], position: index }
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
