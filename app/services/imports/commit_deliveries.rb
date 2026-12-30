module Imports
  class CommitDeliveries
    class UnresolvedRows < StandardError; end

    def initialize(batch:)
      @batch = batch
      @company = batch.company
    end

    def call
      @company.with_lock("FOR NO KEY UPDATE") do
        @batch.reload
        raise UnresolvedRows, "Este lote ya fue confirmado." unless @batch.status == "review"
        reviewer = ReviewDeliveries.new(batch: @batch)
        rows = reviewer.call
        unresolved = rows.count { |row| %w[invalid conflict review].include?(row.status) }
        raise UnresolvedRows, "Hay #{unresolved} fila(s) pendientes de resolver o excluir." if unresolved.positive?

        created = 0
        updated = 0
        duplicates = 0
        touched_routes = []
        changed_dates = []
        rows.each do |row|
          case row.status
          when "duplicate", "excluded"
            duplicates += 1 if row.status == "duplicate"
          when "ready", "update"
            customer = row.customer
            date = reviewer.date_for(row.data["scheduled_date"])
            attrs = reviewer.attributes_for(row.data)
            if row.status == "update"
              delivery = @company.deliveries.find(row.delivery_id)
              delivery.stop.lock!
              raise UnresolvedRows, "La entrega de la fila #{row.row_number} ya está cerrada u omitida." if delivery.stop.closed? || delivery.stop.status == "skipped"
              raise UnresolvedRows, "El recorrido de la fila #{row.row_number} ya no admite cambios." if delivery.stop.delivery_route && !delivery.stop.delivery_route.editable?
              delivery.assign_attributes(attrs)
              if retry_visit?(delivery.stop) && (delivery.changed - [ "notes" ]).any?
                raise UnresolvedRows, "La entrega de la fila #{row.row_number} tiene un reintento pendiente. Conciliá sus importes y bultos desde administración."
              end
              delivery.save!
              stop = delivery.stop
              updated += 1
              row.update!(status: "updated", message: "Actualizada.")
            else
              stop = find_or_create_visit(customer, date, attrs)
              delivery = @company.deliveries.create!(attrs.merge(customer: customer, stop: stop, scheduled_date: date))
              row.update!(delivery: delivery, status: "created", message: "Importada.")
              created += 1
            end
            aggregate_visit!(stop)
            touched_routes << stop.delivery_route if stop.delivery_route
            changed_dates << date
          end
        end
        Planning::RefreshRoutes.call(routes: touched_routes)
        today = Time.current.in_time_zone(@company.time_zone).to_date
        changed_dates.uniq.each do |date|
          next if date < today

          Routing::ClusterPlanner.new(company: @company, scheduled_date: date).call
          Planning::RefreshRoutes.call(routes: @company.delivery_routes.for_date(date).where(status: "draft").to_a)
        end
        @batch.update!(status: "committed", committed_at: Time.current,
          created_count: created, updated_count: updated, duplicate_count: duplicates)
        { created: created, updated: updated, duplicates: duplicates }
      end
    end

    private

    def find_or_create_visit(customer, date, attrs)
      candidates = @company.stops.where(customer: customer, scheduled_date: date, status: "pending")
        .includes(:delivery_route, :deliveries).order(:id)
      stop = candidates.find do |candidate|
        (candidate.delivery_route.nil? || candidate.delivery_route.editable?) &&
          (candidate.customer_schedule_id.present? || candidate.deliveries.any?) &&
          !retry_visit?(candidate) &&
          compatible_window?(candidate, attrs)
      end
      if stop
        stop.lock!
        raise UnresolvedRows, "La visita del cliente #{customer.display_name} cambió; revisá el lote." if stop.status != "pending" || (stop.delivery_route && !stop.delivery_route.editable?)
        return stop
      end

      mode = attrs[:window_start].present? ? "window" : (customer.time_window_mode.presence || "any")
      @company.stops.create!(customer: customer, scheduled_date: date, status: "pending",
        time_window_mode: mode,
        window_start: attrs[:window_start] || (mode == "window" ? customer.window_start : nil),
        window_end: attrs[:window_end] || (mode == "window" ? customer.window_end : nil),
        preferred_time: mode == "preferred" ? customer.preferred_time : nil,
        notes: customer.notes)
    end

    def compatible_window?(stop, attrs)
      return true if attrs[:window_start].blank?
      return true if stop.time_window_mode != "window"
      attrs[:window_start] < stop.window_end && attrs[:window_end] > stop.window_start
    end

    def aggregate_visit!(stop)
      return if retry_visit?(stop)

      deliveries = stop.deliveries.order(:id).to_a
      windows = deliveries.select { |d| d.window_start.present? }
      if windows.any?
        start_time = windows.map(&:window_start).max
        end_time = windows.map(&:window_end).min
        if stop.customer_schedule_id.present? && stop.time_window_mode == "window"
          schedule_start = stop.customer_schedule.effective_window_start
          schedule_end = stop.customer_schedule.effective_window_end
          start_time = [ start_time, schedule_start ].max if schedule_start
          end_time = [ end_time, schedule_end ].min if schedule_end
        end
        raise UnresolvedRows, "Los horarios del cliente #{stop.customer.display_name} no se superponen." unless start_time < end_time
        stop.time_window_mode = "window"
        stop.window_start = start_time
        stop.window_end = end_time
        stop.preferred_time = nil
      else
        source = stop.customer_schedule || stop.customer
        mode = stop.customer_schedule ? source.effective_time_window_mode : source.time_window_mode
        stop.time_window_mode = mode.presence || "any"
        stop.window_start = stop.time_window_mode == "window" ? (stop.customer_schedule ? source.effective_window_start : source.window_start) : nil
        stop.window_end = stop.time_window_mode == "window" ? (stop.customer_schedule ? source.effective_window_end : source.window_end) : nil
        stop.preferred_time = stop.time_window_mode == "preferred" ? (stop.customer_schedule ? source.effective_preferred_time : source.preferred_time) : nil
      end
      stop.packages_count = deliveries.sum(&:packages_count)
      stop.weight_kg = deliveries.sum { |d| d.weight_kg.to_d }
      prior_collections = @company.stops.joins(:delivery_attempts)
        .where(delivery_attempts: { delivery_id: deliveries.map(&:id) })
        .where.not(stops: { id: stop.id })
        .distinct.pluck("stops.id", "stops.collected_amount")
        .sum { |_, amount| amount.to_d }
      stop.amount_to_collect = [ deliveries.sum { |d| d.amount_to_collect.to_d } - prior_collections, 0.to_d ].max
      stop.remito_number = deliveries.one? ? deliveries.first.remito_number : nil
      stop.save!
    end

    def retry_visit?(stop)
      stop.deliveries.joins(:delivery_attempts)
        .where.not(delivery_attempts: { stop_id: stop.id }).exists?
    end
  end
end
