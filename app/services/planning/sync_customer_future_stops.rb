module Planning
  class SyncCustomerFutureStops
    def initialize(customer:, previous_usual_driver_id:)
      @customer = customer
      @previous_usual_driver_id = previous_usual_driver_id
    end

    def call
      today = Time.current.in_time_zone(@customer.company.time_zone).to_date
      future_stops = @customer.stops
        .where("scheduled_date >= ?", today)
        .where.not(customer_schedule_id: nil)
        .where(status: "pending")
        .includes(:customer_schedule, :delivery_route)
        .to_a
      return if future_stops.empty?

      affected_draft_routes = []
      remaining_stops = []
      stops_to_reroute = []

      future_stops.each do |stop|
        schedule_valid = @customer.active? && stop.customer_schedule&.active? && stop.customer_schedule.occurs_on?(stop.scheduled_date)
        if !schedule_valid && untouched_draft_or_unassigned?(stop)
          affected_draft_routes << stop.delivery_route if stop.delivery_route&.editable?
          stop.destroy!
        else
          if schedule_valid && @customer.company.water_delivery? && untouched_draft_or_unassigned?(stop)
            previous_driver_id = stop.water_usual_driver_id
            usual_driver_id = stop.customer_schedule.effective_usual_driver&.id
            stop.update!(water_usual_driver_id: usual_driver_id, water_usual_order: stop.customer_schedule.usual_order)
            sync_water_automatic_stop!(stop)
            affected_draft_routes << stop.delivery_route if stop.delivery_route&.editable?
            if previous_driver_id != usual_driver_id && stop.delivery_route&.driver_id == previous_driver_id
              affected_draft_routes << stop.delivery_route
              stop.update!(delivery_route_id: nil, position: 0, estimated_arrival_time: nil, out_of_window: false)
              stops_to_reroute << stop if usual_driver_id.present?
            end
          elsif schedule_valid && !@customer.company.water_delivery? && untouched_draft_or_unassigned?(stop) && !stop.time_window_locked?
            schedule = stop.customer_schedule
            stop.update!(time_window_mode: schedule.effective_time_window_mode,
              preferred_time: schedule.effective_preferred_time,
              window_start: schedule.effective_window_start,
              window_end: schedule.effective_window_end)
            affected_draft_routes << stop.delivery_route if stop.delivery_route&.editable?
          end
          remaining_stops << stop
        end
      end

      if !@customer.company.water_delivery? && @customer.usual_driver_id != @previous_usual_driver_id
        remaining_stops.each do |stop|
          next if @customer.company.water_delivery? && !untouched_draft_or_unassigned?(stop)

          if stop.delivery_route_id.nil?
            stops_to_reroute << stop if @customer.usual_driver_id.present?
          elsif stop.delivery_route&.editable? && @previous_usual_driver_id.present? && stop.delivery_route.driver_id == @previous_usual_driver_id
            affected_draft_routes << stop.delivery_route
            stop.update!(delivery_route_id: nil, position: 0, estimated_arrival_time: nil, out_of_window: false)
            stops_to_reroute << stop if @customer.usual_driver_id.present?
          end
        end
      end

      cleanup_draft_routes!(affected_draft_routes)

      if stops_to_reroute.any?
        stops_to_reroute.group_by(&:scheduled_date).each do |date, date_stops|
          Routing::ClusterPlanner.new(
            company: @customer.company,
            scheduled_date: date,
            stops: date_stops,
            assign_floating: false
          ).call
        end
      end
    end

    private

    def untouched_draft_or_unassigned?(stop)
      return false if stop.assignment_locked?
      return false unless stop.delivery_route_id.nil? || stop.delivery_route&.editable?

      if @customer.company.water_delivery?
        return stop.water_plan_source == "automatic" && stop.remito_number.blank? && stop.deliveries.none?
      end

      stop.remito_number.blank? && stop.merchandise_summary.blank? && stop.amount_to_collect.nil?
    end

    def sync_water_automatic_stop!(stop)
      company = @customer.company
      schedule = stop.customer_schedule
      unless stop.time_window_locked?
        stop.sync_automatic_water_plan!(time_window_mode: schedule.effective_time_window_mode,
          preferred_time: schedule.effective_preferred_time,
          window_start: schedule.effective_window_start,
          window_end: schedule.effective_window_end)
      end
      if stop.catalog_only?
        stop.sync_automatic_water_plan!(notes: @customer.notes,
          time_window_mode: stop.time_window_mode, preferred_time: stop.preferred_time,
          window_start: stop.window_start, window_end: stop.window_end)
        configurations = @customer.customer_products.includes(:product).to_a
        current = stop.stop_product_lines.includes(:product).index_by(&:product_id)
        configurations.each do |entry|
          next unless entry.usual_quantity && entry.product.deleted_at.nil?

          if (line = current.delete(entry.product_id))
            line.update!(planned_quantity: entry.usual_quantity) unless line.planned_quantity == entry.usual_quantity
          else
            product = entry.product
            stop.stop_product_lines.create!(company: company, product: product, product_name: product.name,
              sale_unit: product.sale_unit, planned_quantity: entry.usual_quantity,
              unit_price: product.price,
              returnable_container_type: product.returnable_container_type,
              containers_per_unit: product.returnable_container_type_id ? 1 : nil,
              container_snapshot_known: true, operational: false)
          end
        end
        current.each_value { |line| line.update!(planned_quantity: 0) unless line.operational? || line.planned_quantity.zero? }
        return
      end

      catalog_sizes = company.catalog_water_sizes
      planned_20l = catalog_sizes.include?(20) ? @customer.water_usual_20l : 0
      planned_12l = catalog_sizes.include?(12) ? @customer.water_usual_12l : 0
      stop.sync_automatic_water_plan!(
        water_planned_20l: planned_20l,
        water_planned_12l: planned_12l,
        water_unit_price_20l: stop.water_unit_price_20l,
        water_unit_price_12l: stop.water_unit_price_12l,
        amount_to_collect: planned_20l * stop.water_unit_price_20l.to_d + planned_12l * stop.water_unit_price_12l.to_d,
        notes: @customer.notes,
        time_window_mode: stop.time_window_mode,
        preferred_time: stop.preferred_time,
        window_start: stop.window_start,
        window_end: stop.window_end
      )
    end

    def cleanup_draft_routes!(routes)
      routes.compact.uniq(&:id).each do |route|
        if route.stops.reload.empty?
          if route.empty_draft_without_operations?
            route.destroy!
          elsif route.status == "published"
            Planning::RefreshRoutes.call(routes: [ route ])
          end
        else
          Planning::RefreshRoutes.call(routes: [ route ])
        end
      end
    end
  end
end
