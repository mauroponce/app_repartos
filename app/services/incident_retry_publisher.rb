class IncidentRetryPublisher
  def self.preview(user:, incident_id:, attributes:)
    choice = prepare(user: user, incident_id: incident_id, values: attributes.deep_symbolize_keys)
    { date: choice.fetch(:date).iso8601, departure: choice.fetch(:departure), driver: choice.fetch(:driver).name,
      vehicle: choice[:vehicle]&.name, package_count: choice[:packages],
      available_packages: choice.fetch(:rules).available_packages }
  end

  def self.call(user:, incident_id:, operation_id:, attributes:)
    values = attributes.deep_symbolize_keys
    WorkflowCommands.call(user: user, operation_id: operation_id, payload: { type: "incident_retry_publish", incident_id: incident_id, attributes: values }) do
      choice = prepare(user: user, incident_id: incident_id, values: values)
      company, incident, date, departure, driver, vehicle, orders, packages = choice.values_at(:company, :incident, :date, :departure, :driver, :vehicle, :orders, :packages)
      retry_orders = orders.map do |order|
        DeliveryOrderRescheduler.call(company: company, order_id: order.id, date: date,
          recovery_incident: incident, package_count: packages, package_count_known: true)
      end
      retry_orders.each do |order|
        order.update!(time_preference: "none", preferred_time: nil, window_start: nil, window_end: nil)
      end
      run = company.delivery_runs.new(name: "Reintento ##{incident.id} · #{driver.name}", scheduled_date: date,
        driver: driver, vehicle: vehicle, planning_departure: departure, status: :draft,
        routing_origin: company.depot_latitude && company.depot_longitude ? "company" : "open",
        routing_return_to_depot: company.depot_latitude.present? && company.depot_longitude.present?)
      DeliveryRunPlanner.call(company: company, delivery_run: run, order_ids: retry_orders.map(&:id))
      RoutePublication.use_manual!(user: user, run: run)
      incident.update!(retry_delivery_run: run, status: "follow_up", assigned_to: user)
      company.workflow_events.create!(incident: incident, user: user, action: "retry_published",
        message: "Publicó reintento para #{I18n.l(date)} a las #{departure} con #{driver.name}.",
        changeset: { delivery_run_id: run.id, order_ids: retry_orders.map(&:id) })
      company.internal_notices.find_or_create_by!(user: driver, source_key: "incident:#{incident.id}:retry:#{run.id}") do |notice|
        notice.assign_attributes(sender: user, incident: incident, title: "Reintento publicado",
          body: "Tenés una vuelta nueva para #{I18n.l(date)} a las #{departure}. Revisá tu hoja al sincronizar.")
      end
      { incident_id: incident.id, delivery_run_id: run.id, order_ids: retry_orders.map(&:id) }
    end
  end

  def self.prepare(user:, incident_id:, values:)
    raise WorkflowCommands::Forbidden unless user.manages_customers?
    company = user.company
    incident = company.incidents.find(incident_id)
    raise WorkflowCommands::Conflict, "El caso cambió; revisá el detalle" unless incident.lock_version.to_s == values[:version].to_s
    raise WorkflowCommands::Conflict, "El caso ya tiene un reintento o está cerrado" if incident.terminal? || incident.retry_delivery_run_id
    raise ArgumentError, "Solo una entrega parcial o fallida admite reintento" unless incident.outcome.in?(%w[partial failed]) && incident.visit
    raise ArgumentError, "La hoja original no estaba publicada" unless incident.delivery_run&.published_for_follow_up?
    date = Date.iso8601(values[:date].to_s)
    raise ArgumentError, "Elegí una fecha local actual o posterior al intento" if date < company.local_date || date < incident.delivery_run.scheduled_date
    departure = values[:departure].to_s
    raise ArgumentError, "Ingresá una salida válida" unless PlanningRules.departure_seconds(departure)
    driver = company.users.active.driver.find(values[:driver_id])
    vehicle = company.vehicles.active.find(values[:vehicle_id]) if values[:vehicle_id].present?
    orders = incident.visit.delivery_orders.includes(delivery_order_items: :delivery_item).select(&:reschedulable?)
    raise ArgumentError, "El intento no tiene saldo conocido para reintentar" if orders.empty?
    raise ArgumentError, "Una entrega ya tiene otro reintento" if orders.any?(&:rescheduled_order)
    if orders.length > 1 && (incident.pending_packages.present? || values[:pending_packages].present?)
      raise ArgumentError, "Hay varios pedidos en la parada. Indicá paquetes por pedido antes de publicar."
    end
    packages = values[:pending_packages].presence || incident.pending_packages
    packages = Integer(packages.to_s, 10) if packages.present?
    raise ArgumentError, "Indicá los paquetes pendientes" if company.vehicles_enabled? && company.capacity_control_enabled? && packages.nil?
    raise ArgumentError, "Paquetes pendientes inválidos" if packages && !packages.between?(1, 999_999)
    if date == company.local_date
      now = Time.current.in_time_zone(company.time_zone)
      raise ArgumentError, "La salida debe ser posterior a la hora local actual" if PlanningRules.departure_seconds(departure) <= now.hour * 3600 + now.min * 60
    end
    if date == incident.delivery_run.scheduled_date && driver.id == incident.driver_id
      original_finish = PlanningRules.known_finish_seconds(incident.delivery_run)
      if original_finish && PlanningRules.departure_seconds(departure) < original_finish + company.reload_minutes * 60
        raise ArgumentError, "Dejá tiempo para el regreso y la recarga de la vuelta anterior"
      end
    end
    check_orders = orders.map do |order|
      Struct.new(:package_count, :service_minutes, :visit_kind?).new(order.visit_kind? ? 0 : packages, order.service_minutes, order.visit_kind?)
    end
    rules = PlanningRules.assert_route!(company: company, date: date, driver: driver, vehicle: vehicle,
      departure: departure, orders: check_orders)
    { company: company, incident: incident, date: date, departure: departure, driver: driver,
      vehicle: vehicle, orders: orders, packages: packages, rules: rules }
  end
  private_class_method :prepare
end
