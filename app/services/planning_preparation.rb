class PlanningPreparation
  def self.call(user:, date:, run_id:, revision:, generation_key:, order_ids:, attributes:, repeat_weekly: false, change_scope: nil)
    company = user.company
    company.with_lock do
      user.reload
      raise ArgumentError, "No tenés permiso para preparar rutas" unless user.active? && user.manages_customers?
      raise ArgumentError, "Solo podés planificar hoy o una fecha posterior" if date < company.local_date
      ids = Array(order_ids).map(&:to_s).reject(&:blank?).uniq
      raise ArgumentError, "Agregá al menos una entrega o visita" if ids.empty?
      raise ArgumentError, "La selección contiene pedidos inválidos" unless ids.all? { |id| id.match?(/\A[1-9]\d*\z/) }
      orders = company.delivery_orders.where(id: ids).includes(:customer, :visit, :delivery_order_items).index_by { |order| order.id.to_s }
      raise ArgumentError, "Hay pedidos que ya no están disponibles en esta empresa" unless orders.size == ids.size
      stop_keys = ids.map { |id| orders.fetch(id).planning_key }.uniq
      raise ArgumentError, "Son #{stop_keys.size} paradas; separá la selección en vueltas de hasta 100. No se recortó ningún pedido" if stop_keys.size > RouteOptimization::Problem::MAX_STOPS

      values = attributes.to_h.symbolize_keys
      driver = company.users.active.driver.find(values[:driver_id]) if values[:driver_id].present?
      vehicle = company.vehicles.active.find(values[:vehicle_id]) if values[:vehicle_id].present?
      raise ArgumentError, "Elegí depósito o primer cliente" unless values[:routing_origin].in?(%w[company open])
      if values[:routing_origin] == "company" && (company.depot_latitude.nil? || company.depot_longitude.nil?)
        raise ArgumentError, "Configurá el depósito o elegí empezar en el primer cliente"
      end
      settings = { driver: driver, vehicle: vehicle, planning_departure: values[:planning_departure].presence,
        routing_origin: values[:routing_origin], routing_return_to_depot: values[:routing_origin] == "open" ? false : ActiveModel::Type::Boolean.new.cast(values[:routing_return_to_depot]) }
      supplied_name = values[:name].to_s.strip

      run = if run_id.present?
        company.delivery_runs.find(run_id).tap do |existing|
          raise ArgumentError, "La vuelta cambió; actualizá antes de guardar" unless existing.draft? && existing.scheduled_date == date && existing.updated_at.iso8601(6) == revision
        end
      else
        raise ArgumentError, "Actualizá el planificador antes de crear la vuelta" unless generation_key.to_s.match?(/\A[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\z/i)
        existing = company.delivery_runs.find_by(generation_key: generation_key)
        if existing
          settings[:name_auto] = supplied_name.blank? || (existing.name_auto? && supplied_name == existing.name)
          settings[:name] = settings[:name_auto] ? DeliveryRun.automatic_name(driver: driver, date: date) : supplied_name
          same_settings = settings.all? { |key, value| existing.public_send(key) == value }
          actual = existing.visits.flat_map { |visit| visit.delivery_orders.order(:id).pluck(:id).map(&:to_s) }
          expected = stop_keys.flat_map { |key| ids.select { |id| orders.fetch(id).planning_key == key }.sort_by(&:to_i) }
          raise ArgumentError, "El borrador ya se guardó y cambió; retomá la vuelta desde Rutas del día" unless existing.draft? && existing.scheduled_date == date && same_settings && actual == expected
          return existing
        end
        company.delivery_runs.new(scheduled_date: date, status: :draft, generation_key: generation_key)
      end
      settings[:name_auto] = supplied_name.blank? || (run.persisted? && run.name_auto? && supplied_name == run.name)
      settings[:name] = settings[:name_auto] ? DeliveryRun.automatic_name(driver: driver, date: date) : supplied_name
      ids.each do |id|
        order = orders.fetch(id)
        unless order.pending? && order.scheduled_date == date && (order.visit_id.nil? || order.visit.delivery_run_id == run.id)
          raise ArgumentError, "El pedido ##{id} cambió de fecha, ya tiene resultado o pertenece a otra vuelta. Revisá la selección"
        end
      end
      PlanningRules.assert_route!(company: company, date: date, driver: driver, vehicle: vehicle,
        departure: settings[:planning_departure] || company.routing_departure,
        orders: ids.map { |id| orders.fetch(id) }, excluding_run: run)
      run.route_publication.use_manual! if run.persisted? && run.route_publication && run.route_publication.state != "manual"
      run.assign_attributes(settings)
      run.save!
      removed = run.delivery_orders.pluck(:id).map(&:to_s) - ids
      removed.each { |id| DeliveryRunPlanner.remove(company: company, delivery_run: run, order_id: id) }
      run.reload
      DeliveryRunPlanner.call(company: company, delivery_run: run, order_ids: ids)
      run.reload
      by_key = run.visits.includes(:delivery_orders).index_by { |visit| visit.delivery_orders.first&.planning_key }
      DeliveryRunReorderer.call(company: company, delivery_run: run, visit_ids: stop_keys.map { |key| by_key.fetch(key).id })
      run.reload
      WeeklyRouteManagement.save!(company: company, run: run, order_ids: ids, repeat_weekly: ActiveModel::Type::Boolean.new.cast(repeat_weekly), change_scope: change_scope)
      run.reload
    end
  end
end
