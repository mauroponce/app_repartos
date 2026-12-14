class WeeklyRouteManagement
  def self.save!(company:, run:, order_ids:, repeat_weekly:, change_scope:)
    current = run.weekly_route_template
    if current && change_scope == "once"
      run.update!(weekly_route_auto: false)
      return current
    end
    return if !repeat_weekly && current.nil?
    raise ArgumentError, "Elegí desde cuándo cambia la ruta habitual" if current && change_scope != "future"

    orders = company.delivery_orders.where(id: order_ids).index_by { |order| order.id.to_s }
    schedule_ids = Array(order_ids).filter_map { |id| orders[id.to_s]&.delivery_schedule_id }.uniq
    raise ArgumentError, "Para repetir, seleccioná al menos una visita o entrega semanal" if schedule_ids.empty?
    valid_schedules = company.delivery_schedules.applicable_on(run.scheduled_date).joins(:customer).merge(Customer.active).where(id: schedule_ids).pluck(:id)
    raise ArgumentError, "Una programación semanal ya no corresponde a esta fecha" unless valid_schedules.size == schedule_ids.size

    attrs = { weekday: run.scheduled_date.cwday, driver: run.driver, vehicle: run.vehicle, name: run.name, name_auto: run.name_auto?,
      planning_departure: run.planning_departure || company.routing_departure, routing_origin: run.routing_origin,
      routing_return_to_depot: run.effective_return_to_depot }
    next_version = current && company.weekly_route_templates.where(series_key: current.series_key)
      .where("effective_from > ?", run.scheduled_date).order(:effective_from).first
    until_date = next_version&.effective_from&.-(1.day)
    if current && current.effective_from == run.scheduled_date
      current.update!(attrs.merge(effective_until: until_date))
      current.weekly_route_members.destroy_all
      template = current
    else
      current&.update!(effective_until: run.scheduled_date - 1.day)
      template = company.weekly_route_templates.create!(**attrs, series_key: current&.series_key || SecureRandom.uuid,
        effective_from: run.scheduled_date, effective_until: until_date)
    end
    schedule_ids.each_with_index do |id, index|
      template.weekly_route_members.create!(company: company, delivery_schedule_id: id, position: index + 1)
    end
    warning = if next_version
      "El cambio se aplica hasta el #{I18n.l(until_date, format: '%-d de %B')}. Desde el #{I18n.l(next_version.effective_from, format: '%-d')} ya está programado #{next_version.driver&.name || 'otro repartidor'}"
    end
    run.update!(weekly_route_template: template, weekly_route_auto: false, weekly_route_warning: warning)
    refresh_future_auto_runs!(company: company, template: template, from: run.scheduled_date + 7.days) if current
    template
  end

  def self.remove_draft!(company:, run:, expected_revision: nil, expected_template_revision: nil)
    company.with_lock do
      run = company.delivery_runs.find(run.id)
      raise ArgumentError, "La vuelta cambió; actualizá antes de quitarla" if expected_revision && run.updated_at.iso8601(6) != expected_revision
      if expected_template_revision && run.weekly_route_template&.updated_at&.iso8601(6) != expected_template_revision
        raise ArgumentError, "La ruta habitual cambió; actualizá antes de quitarla"
      end
      raise ArgumentError, "Solo se puede quitar un borrador sin resultados" unless run.draft? && run.editable?
      if (template = run.weekly_route_template)
        company.weekly_route_exceptions.find_or_create_by!(series_key: template.series_key, scheduled_date: run.scheduled_date) do |row|
          row.kind = "skip"
        end
      end
      run.delivery_orders.pluck(:id).each { |id| DeliveryRunPlanner.remove(company: company, delivery_run: run, order_id: id) }
      run.update!(status: :cancelled)
    end
  end

  def self.stop!(company:, run:, from:, expected_revision: nil, expected_template_revision: nil)
    company.with_lock do
      run = company.delivery_runs.find(run.id)
      raise ArgumentError, "La vuelta cambió; actualizá antes de cambiar la repetición" if expected_revision && run.updated_at.iso8601(6) != expected_revision
      template = run.weekly_route_template or raise ArgumentError, "Esta vuelta no se repite"
      raise ArgumentError, "La ruta habitual cambió; actualizá antes de cambiar la repetición" if expected_template_revision && template.updated_at.iso8601(6) != expected_template_revision
      if company.weekly_route_templates.where(series_key: template.series_key).where("effective_from > ?", run.scheduled_date).exists?
        raise ArgumentError, "Hay un cambio posterior programado. Abrí esa hoja antes de dejar de repetir la ruta."
      end
      raise ArgumentError, "La fecha debe ser un #{I18n.l(run.scheduled_date, format: '%A')} posterior" unless from.cwday == template.weekday && from >= run.scheduled_date
      exception = company.weekly_route_exceptions.find_or_initialize_by(series_key: template.series_key, scheduled_date: from)
      exception.kind = "stop"
      exception.save!
      company.delivery_runs.where(scheduled_date: from.., weekly_route_auto: true, status: :draft)
        .joins(:weekly_route_template).where(weekly_route_templates: { series_key: template.series_key }).find_each do |future|
          next if future.route_publication || future.route_optimization_proposals.exists? || future.manual_route_calculation
          future.delivery_orders.pluck(:id).each { |id| DeliveryRunPlanner.remove(company: company, delivery_run: future, order_id: id) }
          future.update!(status: :cancelled)
        end
    end
  end

  def self.refresh_future_auto_runs!(company:, template:, from:)
    company.delivery_runs.where(scheduled_date: from.., weekly_route_auto: true, status: :draft)
      .joins(:weekly_route_template).where(weekly_route_templates: { series_key: template.series_key }).find_each do |future|
        next if template.effective_until && future.scheduled_date > template.effective_until
        next if future.route_publication || future.route_optimization_proposals.exists? || future.manual_route_calculation
        applicable = company.delivery_schedules.applicable_on(future.scheduled_date).joins(:customer).merge(Customer.active)
          .where(id: template.weekly_route_members.pluck(:delivery_schedule_id)).pluck(:id)
        desired = company.delivery_orders.pending.where(scheduled_date: future.scheduled_date, delivery_schedule_id: applicable).index_by(&:delivery_schedule_id)
        ordered = template.weekly_route_members.filter_map { |member| desired[member.delivery_schedule_id] }
        current_ids = future.delivery_orders.pluck(:id)
        (current_ids - ordered.map(&:id)).each { |id| DeliveryRunPlanner.remove(company: company, delivery_run: future, order_id: id) }
        if ordered.empty?
          future.update!(status: :cancelled)
          next
        end
        unassigned = ordered.select { |order| order.visit_id.nil? }
        DeliveryRunPlanner.call(company: company, delivery_run: future, order_ids: unassigned.map(&:id)) if unassigned.any?
        driver = template.driver if template.driver&.active?
        vehicle = template.vehicle if template.vehicle&.active?
        warning = ordered.any? { |order| order.visit&.delivery_run_id != future.id } ? "Una obligación semanal ya está en otra vuelta; resolvé el conflicto." : nil
        future.update!(weekly_route_template: template, driver: driver, vehicle: vehicle,
          name: template.name_auto? ? DeliveryRun.automatic_name(driver: driver, date: future.scheduled_date) : template.name,
          name_auto: template.name_auto?,
          planning_departure: template.planning_departure, routing_origin: template.routing_origin,
          routing_return_to_depot: template.routing_return_to_depot, weekly_route_warning: warning)
        by_key = future.visits.includes(:delivery_orders).index_by { |visit| visit.delivery_orders.first&.planning_key }
        keys = ordered.select { |order| order.visit&.delivery_run_id == future.id }.map(&:planning_key).uniq
        DeliveryRunReorderer.call(company: company, delivery_run: future, visit_ids: keys.filter_map { |key| by_key[key]&.id }) if keys.size == future.visits.size
      end
  end
end
