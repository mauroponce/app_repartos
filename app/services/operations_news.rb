class OperationsNews
  Entry = Data.define(:key, :occurred_at, :label, :actor, :run, :visit, :order)

  def initialize(company:, date:)
    @company = company
    @range = date.in_time_zone(company.time_zone).all_day
  end

  def entries
    @entries ||= (status_entries + run_entries + incident_entries + dispatch_entries + driver_entries + vehicle_entries)
      .sort_by { |entry| [ -entry.occurred_at.to_f, entry.key ] }.first(40)
  end

  private

  def status_entries
    @company.delivery_status_events.where(occurred_at: @range, to_status: %w[completed needs_attention])
      .where.not(source: "baseline").includes(:user, :delivery_run, visit: [ :delivery_run, :delivery_orders ],
        delivery_order: [ { visit: :delivery_run }, { delivery_order_items: :delivery_item } ]).order(id: :desc).limit(80).filter_map do |event|
      order = event.delivery_order
      visit = event.visit || order&.visit
      run = event.delivery_run || visit&.delivery_run
      label = if order&.delivery_kind?
        case order.fulfillment_result
        when "full" then "Entrega completa"
        when "partial" then "Entrega parcial"
        when "none" then "Intento fallido"
        else "Entrega con resultado por revisar"
        end
      elsif event.visit_id && visit&.completed? && visit.delivery_orders.all?(&:visit_kind?)
        "Visita sin mercadería realizada"
      end
      Entry.new(key: "status:#{event.id}", occurred_at: event.occurred_at,
        label: with_device_time(label, event.occurred_at, event.client_occurred_at),
        actor: event.user&.name, run: run, visit: visit, order: order) if label
    end
  end

  def run_entries
    @company.delivery_runs.where("start_received_at BETWEEN :start AND :finish OR finish_received_at BETWEEN :start AND :finish",
      start: @range.begin, finish: @range.end).includes(:driver).flat_map do |run|
      [ [ "inicio declarado", run.start_received_at, run.declared_started_at ],
        [ "fin de jornada declarado", run.finish_received_at, run.declared_finished_at ] ].filter_map do |label, time, declared|
        Entry.new(key: "run:#{run.id}:#{label}", occurred_at: time,
          label: with_device_time(label.capitalize, time, declared),
          actor: run.driver&.name, run: run, visit: nil, order: nil) if time && @range.cover?(time)
      end
    end
  end

  def incident_entries
    @company.incidents.where(created_at: @range, source: "manual").includes(:reporter, :delivery_run, :visit).order(id: :desc).limit(40).map do |incident|
      Entry.new(key: "incident:#{incident.id}", occurred_at: incident.created_at,
        label: "Incidencia registrada: #{Incident::KINDS.fetch(incident.kind, incident.kind)}",
        actor: incident.reporter&.name, run: incident.delivery_run, visit: incident.visit, order: nil)
    end
  end

  def dispatch_entries
    @company.delivery_dispatch_changes.where(created_at: @range).includes(:user, delivery_order: { visit: :delivery_run }).order(id: :desc).limit(40).map do |change|
      before = change.before_data
      after = change.after_data
      label = before["date"] != after["date"] ? "Entrega reprogramada" : "Entrega transferida"
      label = "#{label}: #{change.reason}" if change.reason.present?
      Entry.new(key: "dispatch:#{change.id}", occurred_at: change.created_at, label: label,
        actor: change.user&.name, run: change.delivery_order.visit&.delivery_run, visit: change.delivery_order.visit,
        order: change.delivery_order)
    end
  end

  def driver_entries
    @company.delivery_run_driver_changes.where(created_at: @range).includes(:user, :delivery_run).order(id: :desc).limit(40).map do |change|
      Entry.new(key: "driver:#{change.id}", occurred_at: change.created_at, label: "Repartidor cambiado",
        actor: change.user&.name, run: change.delivery_run, visit: nil, order: nil)
    end
  end

  def vehicle_entries
    @company.delivery_run_vehicle_changes.where(created_at: @range).includes(:user, :delivery_run).order(id: :desc).limit(40).map do |change|
      Entry.new(key: "vehicle:#{change.id}", occurred_at: change.created_at, label: "Vehículo cambiado",
        actor: change.user&.name, run: change.delivery_run, visit: nil, order: nil)
    end
  end

  def with_device_time(label, received, declared)
    return label unless label && received && declared
    server_clock = received.in_time_zone(@company.time_zone).strftime("%H:%M")
    device_clock = declared.in_time_zone(@company.time_zone).strftime("%H:%M")
    server_clock == device_clock ? label : "#{label} (dispositivo: #{device_clock})"
  end
end
