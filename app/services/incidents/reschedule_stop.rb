module Incidents
  class RescheduleStop
    InvalidTarget = Class.new(StandardError)
    Result = Struct.new(:stop, :error, keyword_init: true) do
      def success?
        stop.present? && error.blank?
      end
    end

    def initialize(incident:, actor:, target_date:, target_driver_id: nil, notes: nil, delivery_ids: nil, pending_amount_to_collect: nil, amount_adjustment_reason: nil)
      @incident = incident
      @company = incident.company
      @actor = actor
      @target_date = parse_date(target_date)
      @target_driver_id = target_driver_id.presence
      @notes = notes.to_s.strip
      @delivery_ids = Array(delivery_ids).reject(&:blank?).map(&:to_i).uniq
      @pending_amount_to_collect = pending_amount_to_collect
      @amount_adjustment_reason = amount_adjustment_reason.to_s.strip
    end

    def call
      if @company.water_delivery? && (@pending_amount_to_collect.present? || @delivery_ids.any?)
        return Result.new(error: "El reintento de agua se define por bidones pendientes, sin remitos ni saldo manual.")
      end
      unless @incident.can_reschedule?
        return Result.new(error: "Esta incidencia no admite reprogramación o ya tiene un reintento asociado.")
      end

      if @target_date.nil? || @target_date < @incident.scheduled_date
        return Result.new(error: "Elegí una fecha igual o posterior a la fecha original (#{@incident.scheduled_date.strftime('%d/%m/%Y')}).")
      end

      original_stop = @incident.stop
      target_driver = @target_driver_id ? @company.drivers.active.find_by(id: @target_driver_id) : nil
      if @target_driver_id.present? && target_driver.nil?
        return Result.new(error: "Elegí un repartidor activo válido.")
      end

      if @target_date == @incident.scheduled_date && target_driver.nil? && @company.stops.unassigned.exists?(scheduled_date: @target_date, customer_id: original_stop.customer_id)
        return Result.new(error: "El cliente ya tiene una parada pendiente sin asignar en esa fecha.")
      end

      new_stop = nil
      target_route = nil

      @company.with_lock("FOR NO KEY UPDATE") do
        original_stop.lock!
        @incident.lock!
        unless @incident.can_reschedule?
          @incident.errors.add(:base, "Esta incidencia ya tiene un reintento o fue cerrada.")
          raise ActiveRecord::RecordInvalid.new(@incident)
        end
        target_route = resolve_or_create_target_route(target_driver)
        next_pos = target_route ? (target_route.stops.maximum(:position) || 0) + 1 : 0

        packages, summary, amount = if @company.water_delivery?
          if original_stop.catalog_only?
            lines = original_stop.stop_product_lines.to_a
            quantities = lines.to_h { |line| [ line.id, @incident.outcome == "partial" ? line.pending_quantity : line.planned_quantity ] }
            selected = lines.select { |line| quantities.fetch(line.id).positive? }
            estimate = selected.any? { |line| line.unit_price.nil? } ? nil : selected.sum(BigDecimal("0")) { |line| quantities.fetch(line.id) * line.unit_price }
            [ nil, nil, estimate ]
          else
            planned = water_retry_quantities(original_stop)
            [ nil, nil, planned.fetch(20) * original_stop.water_unit_price_20l.to_d + planned.fetch(12) * original_stop.water_unit_price_12l.to_d ]
          end
        else
          pending_payload_for(original_stop)
        end
        if @incident.outcome == "partial" && original_stop.deliveries.exists?
          @delivery_ids = original_stop.deliveries.pluck(:id) if original_stop.deliveries.count == 1 && @delivery_ids.empty?
          if @delivery_ids.empty?
            original_stop.errors.add(:base, "Indicá qué remitos quedaron pendientes antes de programar el reintento.")
            raise ActiveRecord::RecordInvalid.new(original_stop)
          end
        end
        if @pending_amount_to_collect.present?
          requested_amount = BigDecimal(@pending_amount_to_collect.to_s)
          if original_stop.company.water_enabled? && original_stop.water_pending_value.positive? && requested_amount != amount && @amount_adjustment_reason.length < 10
            original_stop.errors.add(:base, "Indicá un motivo de al menos 10 caracteres para ajustar el importe pendiente.")
            raise ActiveRecord::RecordInvalid.new(original_stop)
          end
          amount = requested_amount
          if amount.negative?
            original_stop.errors.add(:base, "El saldo a cobrar no puede ser negativo.")
            raise ActiveRecord::RecordInvalid.new(original_stop)
          end
        end
        composed_notes = [
          @notes.presence || "Reintento por incidencia ##{@incident.id}",
          original_stop.notes
        ].compact_blank.uniq.join(" · ")

        new_stop = @company.stops.create!(
          scheduled_date: @target_date,
          delivery_route: target_route,
          customer: original_stop.customer,
          dynamic_delivery_mode_override: original_stop.dynamic_delivery_required?,
          catalog_only_mode_override: original_stop.catalog_only?,
          customer_schedule: nil,
          position: next_pos,
          assignment_locked: true,
          status: "pending",
          remito_number: @company.water_delivery? ? nil : original_stop.remito_number,
          merchandise_summary: summary,
          packages_count: packages,
          weight_kg: @company.water_delivery? || @incident.outcome == "partial" ? nil : original_stop.weight_kg,
          amount_to_collect: amount,
          water_planned_20l: @company.water_delivery? ? water_retry_quantities(original_stop).fetch(20) : (original_stop.company.water_enabled? ? original_stop.water_pending_20l : 0),
          water_planned_12l: @company.water_delivery? ? water_retry_quantities(original_stop).fetch(12) : (original_stop.company.water_enabled? ? original_stop.water_pending_12l : 0),
          water_unit_price_20l: original_stop.water_unit_price_20l,
          water_unit_price_12l: original_stop.water_unit_price_12l,
          water_demand_confirmed: @company.water_delivery? && (@incident.outcome == "partial" || original_stop.water_demand_confirmed?),
          water_plan_source: @company.water_delivery? ? "manual" : original_stop.water_plan_source,
          notes: composed_notes,
          time_window_mode: original_stop.time_window_mode,
          preferred_time: original_stop.preferred_time,
          window_start: original_stop.window_start,
          window_end: original_stop.window_end
        )

        if original_stop.catalog_only?
          original_stop.stop_product_lines.each do |line|
            quantity = @incident.outcome == "partial" ? line.pending_quantity : line.planned_quantity
            next unless quantity.positive?
            new_stop.stop_product_lines.create!(company: @company, product: line.product, product_name: line.product_name,
              sale_unit: line.sale_unit, planned_quantity: quantity, unit_price: line.unit_price,
              returnable_container_type_id: line.returnable_container_type_id, containers_per_unit: line.containers_per_unit,
              container_snapshot_known: line.container_snapshot_known?, operational: false)
          end
        end

        unless @company.water_delivery?
          Deliveries::CarryToVisit.new(source_stop: original_stop, target_stop: new_stop,
            delivery_ids: @incident.outcome == "partial" && original_stop.deliveries.exists? ? @delivery_ids : nil).call
        end

        if @incident.outcome == "not_delivered" && @target_date > original_stop.scheduled_date && original_stop.status == "not_delivered"
          original_stop.update!(status: "rescheduled", rescheduled_to_date: @target_date)
        end

        @incident.update!(rescheduled_stop: new_stop, status: "in_progress")

        assignment_desc = if target_route
          "asignada a #{target_driver.name} (#{DeliveryRoute::STATUS_LABELS[target_route.status].downcase})"
        else
          "en paradas sin asignar para planificar"
        end

        @incident.incident_events.create!(
          company: @company,
          actor: @actor,
          actor_name: @actor.name,
          kind: "rescheduled",
          description: original_stop.catalog_only? ?
            "Programó reintento de agua para el #{@target_date.strftime('%d/%m/%Y')} (#{assignment_desc}). Productos previstos: #{new_stop.stop_product_lines.map { |line| "#{line.planned_quantity} #{line.product_name}" }.join(', ').presence || 'ninguno'}. Observación: #{@notes.presence || 'sin observación'}." :
            @company.water_delivery? ?
            "Programó reintento de agua para el #{@target_date.strftime('%d/%m/%Y')} (#{assignment_desc}). Bidones previstos: #{new_stop.water_planned_20l} de 20 L y #{new_stop.water_planned_12l} de 12 L. Observación: #{@notes.presence || 'sin observación'}." :
            "Programó reintento para el #{@target_date.strftime('%d/%m/%Y')} (#{assignment_desc}). " \
            "Remitos pendientes: #{@delivery_ids.join(', ').presence || 'visita sin remitos'}; " \
            "saldo revisado: #{amount || 'sin importe'}; ajuste: #{@amount_adjustment_reason.presence || 'sin ajuste'}; observación: #{@notes.presence || 'sin observación'}.",
          occurred_at: Time.current
        )
      end

      Planning::RefreshRoutes.call(routes: [ target_route ], inserted_stops: [ new_stop ]) if new_stop && target_route

      Result.new(stop: new_stop)
    rescue ActiveRecord::RecordInvalid => e
      Result.new(error: e.record.errors.full_messages.to_sentence)
    rescue InvalidTarget => e
      Result.new(error: e.message)
    rescue ArgumentError
      Result.new(error: "Indicá un saldo a cobrar válido.")
    end

    private

    def water_retry_quantities(stop)
      [ 20, 12 ].to_h do |size|
        value = @incident.outcome == "partial" ? stop.public_send("water_pending_#{size}l") : stop.public_send("water_planned_#{size}l")
        [ size, value ]
      end
    end

    def resolve_or_create_target_route(driver)
      return nil unless driver

      existing = @company.delivery_routes
        .for_date(@target_date)
        .where(driver_id: driver.id).active
        .order(:id)
        .first
      if existing
        raise InvalidTarget, "El repartidor ya finalizó su recorrido; elegí otro destino." if existing.status == "completed"
        return existing
      end

      route = @company.delivery_routes.create!(
        scheduled_date: @target_date,
        driver: driver,
        departure_time: @company.default_departure_time,
        origin_type: @company.routing_depot_coordinates ? "depot" : "first_stop",
        return_to_depot: @company.routing_depot_coordinates.present? && @company.return_to_depot?
      )
      route.record_event!(
        kind: "created",
        description: "Ruta creada al reprogramar incidencia ##{@incident.id} para #{driver.name}",
        actor: @actor
      )
      route
    end

    def pending_payload_for(original_stop)
      if original_stop.company.water_enabled? && (original_stop.water_pending_20l.positive? || original_stop.water_pending_12l.positive?)
        pending = [
          ("#{original_stop.water_pending_20l} bidones de 20 L" if original_stop.water_pending_20l.positive?),
          ("#{original_stop.water_pending_12l} bidones de 12 L" if original_stop.water_pending_12l.positive?)
        ].compact.join(" y ")
        return [ @incident.pending_packages_count, pending, original_stop.water_retry_amount ]
      end
      if @incident.outcome == "partial"
        pkgs = @incident.pending_packages_count.presence || original_stop.packages_count
        summary = @incident.pending_merchandise_summary.presence || original_stop.merchandise_summary
        remaining = original_stop.amount_to_collect.to_d - original_stop.collected_amount.to_d
        amount = remaining.positive? ? remaining : nil
        [ pkgs, summary, amount ]
      else
        amount = original_stop.amount_to_collect.nil? ? nil :
          [ original_stop.amount_to_collect.to_d - original_stop.collected_amount.to_d, 0.to_d ].max
        [ original_stop.packages_count, original_stop.merchandise_summary, amount ]
      end
    end

    def parse_date(raw)
      return nil if raw.blank?
      raw.is_a?(Date) ? raw : Date.parse(raw.to_s)
    rescue ArgumentError
      nil
    end
  end
end
