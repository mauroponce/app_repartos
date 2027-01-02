module Planning
  class ResolvePastStops
    InvalidResolution = Class.new(StandardError)
    Result = Struct.new(:processed, :targets, :error, keyword_init: true) do
      def success? = error.nil?
    end

    def initialize(company:, actor:, stop_ids:, kind:, target_date: nil, target_driver_id: nil,
      link_existing_stop_id: nil, reason: nil)
      @company = company
      @actor = actor
      @ids = Array(stop_ids).map(&:to_i).uniq.sort
      @kind = kind.to_s
      @target_date = parse_date(target_date)
      @target_driver_id = target_driver_id.presence
      @link_existing_stop_id = link_existing_stop_id.presence
      @reason = reason.to_s.strip
    end

    def call
      raise InvalidResolution, "Seleccioná visitas para resolver." if @ids.empty?
      raise InvalidResolution, "Elegí una acción válida." unless %w[rescheduled skipped].include?(@kind)
      raise InvalidResolution, "Indicá un motivo para la omisión." if @kind == "skipped" && @reason.blank?
      if @kind == "rescheduled" && (@target_date.nil? || @target_date < today)
        raise InvalidResolution, "Elegí una fecha de destino desde hoy en adelante."
      end
      raise InvalidResolution, "La vinculación a una visita existente se hace de a una visita." if @ids.many? && @link_existing_stop_id

      targets = []
      created_targets = []
      processed = []
      @company.with_lock("FOR NO KEY UPDATE") do
        stops = @company.stops.where(id: @ids).order(:id).to_a
        raise InvalidResolution, "Una de las visitas no pertenece a esta empresa." unless stops.size == @ids.size
        stops.each(&:lock!)
        stops.each do |stop|
          validate_source!(stop)
          target = @kind == "rescheduled" ? reschedule!(stop) : nil
          stop.update!(status: @kind, rescheduled_to_date: target&.scheduled_date)
          @company.stop_resolutions.create!(original_stop: stop, target_stop: target, resolved_by: @actor,
            kind: @kind, reason: @reason.presence, resolved_at: Time.current)
          if target && stop.deliveries.exists?
            if @link_existing_stop_id
              raise InvalidResolution, "La visita existente tiene remitos propios. Revisá las entregas antes de vincularlas."
            end
            Deliveries::CarryToVisit.new(source_stop: stop, target_stop: target).call
          end
          targets << target if target
          created_targets << target if target&.previously_new_record?
          processed << stop
        end
        created_targets.uniq.each do |target|
          Planning::RefreshRoutes.call(routes: [ target.delivery_route ], inserted_stops: [ target ]) if target.delivery_route
        end
      end
      created_targets.uniq.each do |target|
        DriverSync::BroadcastTrackingUpdate.after_commit(delivery_route: target.delivery_route) if target.delivery_route
      end
      processed.map(&:delivery_route).compact.uniq.each do |route|
        DriverSync::BroadcastTrackingUpdate.after_commit(delivery_route: route)
      end
      Result.new(processed: processed, targets: targets)
    rescue InvalidResolution, ActiveRecord::RecordInvalid, ActiveRecord::RecordNotUnique => e
      Result.new(processed: [], targets: [], error: e.is_a?(ActiveRecord::RecordInvalid) ? e.record.errors.full_messages.to_sentence : e.message)
    end

    def self.next_delivery_date(stop, from:)
      schedule = stop.customer_schedule
      if schedule&.active?
        next_date = schedule.next_visit_on(from: from)
        return next_date if next_date
      end
      driver = stop.delivery_route&.driver
      (0..30).map { |offset| from + offset.days }.find do |date|
        driver.nil? || driver.active? && driver.works_on?(date) && !driver.absent_on?(date)
      end || from
    end

    private

    def today = Time.current.in_time_zone(@company.time_zone).to_date

    def parse_date(value)
      return value if value.is_a?(Date)
      Date.iso8601(value.to_s) if value.present?
    rescue ArgumentError
      nil
    end

    def validate_source!(stop)
      raise InvalidResolution, "La visita ya fue resuelta; actualizá la pantalla." unless stop.status == "pending" && stop.scheduled_date < today && !stop.resolution
      raise InvalidResolution, "El cliente está inactivo." if @kind == "rescheduled" && !stop.customer.active?
      raise InvalidResolution, "El domicilio cambió; revisá la visita original antes de reprogramar." if
        @kind == "rescheduled" && stop.address_snapshot.present? && stop.address_snapshot != stop.customer.full_address
      raise InvalidResolution, "El domicilio no está disponible." if @kind == "rescheduled" && (stop.customer.street.blank? || stop.customer.locality.nil?)
    end

    def reschedule!(stop)
      schedules = @company.customer_schedules.active.where(customer_id: stop.customer_id).select { |schedule| schedule.occurs_on?(@target_date) }
      Planning::MaterializeDayStops.new(company: @company, scheduled_date: @target_date,
        schedule_ids: schedules.map(&:id)).call if schedules.any?
      candidates = @company.stops.for_date(@target_date).where(customer_id: stop.customer_id).where.not(status: "skipped").order(:id).to_a
      if candidates.any?
        selected = if @link_existing_stop_id == "scheduled"
          matches = candidates.select { |candidate| candidate.customer_schedule_id && candidate.visit_address == stop.visit_address }
          matches.one? ? matches.first : nil
        else
          candidates.find { |candidate| candidate.id.to_s == @link_existing_stop_id.to_s }
        end
        raise InvalidResolution, "Ya hay una visita para este cliente en esa fecha. Elegí vincularla expresamente o seleccioná otra fecha." unless selected
        selected.lock!
        raise InvalidResolution, "La visita existente no es compatible con el domicilio original." unless selected.visit_address == stop.visit_address
        raise InvalidResolution, "La visita existente ya fue cerrada." unless selected.status == "pending"
        return selected
      end
      raise InvalidResolution, "La visita elegida para vincular ya no existe." if @link_existing_stop_id

      driver = destination_driver(stop)
      route = destination_route(driver)
      target = @company.stops.create!(
        scheduled_date: @target_date, delivery_route: route, customer: stop.customer,
        customer_schedule: nil, position: route ? (route.stops.maximum(:position) || 0) + 1 : 0,
        assignment_locked: route.present?, status: "pending",
        dynamic_delivery_mode_override: stop.dynamic_delivery_required?, catalog_only_mode_override: stop.catalog_only?,
        remito_number: stop.remito_number, merchandise_summary: stop.merchandise_summary,
        packages_count: stop.packages_count, weight_kg: stop.weight_kg, amount_to_collect: stop.amount_to_collect,
        water_planned_20l: stop.water_planned_20l, water_planned_12l: stop.water_planned_12l,
        water_unit_price_20l: stop.water_unit_price_20l, water_unit_price_12l: stop.water_unit_price_12l,
        water_demand_confirmed: stop.water_demand_confirmed, water_plan_source: "manual",
        notes: stop.notes, time_window_mode: stop.time_window_mode, preferred_time: stop.preferred_time,
        window_start: stop.window_start, window_end: stop.window_end
      )
      if @company.water_delivery?
        stop.stop_product_lines.includes(:product).each do |line|
          next if !stop.catalog_only? && line.product.historical_key.present?
          target.stop_product_lines.create!(company: @company, product: line.product,
            product_name: line.product_name, sale_unit: line.sale_unit,
            planned_quantity: line.planned_quantity, unit_price: line.unit_price,
            returnable_container_type_id: line.returnable_container_type_id,
            containers_per_unit: line.containers_per_unit, container_snapshot_known: line.container_snapshot_known?,
            operational: false, requested: line.requested?)
        end
      end
      target
    end

    def destination_driver(stop)
      return nil if @target_driver_id == "none"
      id = @target_driver_id || stop.delivery_route&.driver_id
      return nil unless id
      driver = @company.drivers.active.find_by(id: id)
      available = driver && driver.works_on?(@target_date) && !driver.absent_on?(@target_date)
      raise InvalidResolution, "El repartidor elegido no está disponible en esa fecha." if @target_driver_id && !available
      available ? driver : nil
    end

    def destination_route(driver)
      return nil unless driver
      route = @company.delivery_routes.for_date(@target_date).where(driver_id: driver.id).active.order(:id).first
      if route
        route.lock!
        raise InvalidResolution, "El recorrido de destino ya finalizó." if route.status == "completed"
        return route
      end
      @company.delivery_routes.create!(scheduled_date: @target_date, driver: driver, status: "draft",
        departure_time: driver.shift_for(@target_date)&.dig("start").presence || @company.default_departure_time,
        origin_type: @company.routing_depot_coordinates ? "depot" : "first_stop",
        return_to_depot: @company.routing_depot_coordinates.present? && @company.return_to_depot?)
    end
  end
end
