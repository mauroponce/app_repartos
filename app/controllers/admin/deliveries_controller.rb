require "csv"

module Admin
  class DeliveriesController < BaseController
    before_action :require_remitos!
    def index
      @date = parse_scheduled_date(params[:date])
      @deliveries = filtered_scope.for_visit_date(@date).order(:id)
      @counts = { total: current_company.deliveries.for_visit_date(@date).count,
        unassigned: current_company.deliveries.for_visit_date(@date).where(stops: { delivery_route_id: nil }).count,
        address: current_company.deliveries.for_visit_date(@date).joins(:customer).where.not(customers: { location_status: "confirmed" }).count }
      @routes = current_company.delivery_routes.for_date(@date).where(status: "draft").includes(:driver, :vehicle).order(:id)
      @drivers = current_company.drivers.order(:name).pluck(:name, :id)
      @vehicles = current_company.vehicles.order(:name).map { |vehicle| [ vehicle.display_name, vehicle.id ] }
      @page = [ params[:page].to_i, 1 ].max
      @total = @deliveries.count
      @deliveries = @deliveries.includes(:customer, stop: { delivery_route: [ :driver, :vehicle ] })
        .limit(50).offset((@page - 1) * 50)
    end

    def bulk_assign
      date = parse_scheduled_date(params[:date])
      route = current_company.delivery_routes.for_date(date).where(status: "draft").find(params[:delivery_route_id])
      ids = Array(params[:delivery_ids]).map(&:to_i).uniq
      deliveries = current_company.deliveries.for_visit_date(date).where(id: ids).includes(stop: :delivery_route).to_a
      raise ArgumentError, "Seleccioná entregas de esta fecha." if ids.empty? || deliveries.size != ids.size
      stops = deliveries.map(&:stop).uniq(&:id)
      raise ArgumentError, "Hay visitas cerradas o en rutas publicadas." if stops.any? { |s| s.closed? || (s.delivery_route && s.delivery_route.status != "draft") }
      current_company.with_lock do
        route.lock!
        raise ArgumentError, "El recorrido ya no está en borrador." unless route.status == "draft"
        stops.each(&:lock!)
        raise ArgumentError, "Una visita cambió de estado; actualizá la bandeja." if stops.any? { |s| s.closed? || (s.delivery_route && s.delivery_route.reload.status != "draft") }
        next_pos = (route.stops.maximum(:position) || 0) + 1
        old_routes = stops.filter_map(&:delivery_route).uniq(&:id)
        stops.each do |stop|
          stop.update!(delivery_route: route, position: next_pos)
          next_pos += 1
        end
        (old_routes + [ route ]).uniq(&:id).each(&:recalculate_estimates!)
      end
      redirect_to admin_deliveries_path(date: date), notice: "Se asignaron #{deliveries.size} entregas en #{stops.size} parada(s)."
    rescue ActiveRecord::RecordNotFound, ArgumentError => error
      redirect_to admin_deliveries_path(date: params[:date]), alert: error.message
    end

    def export
      start_date = parse_scheduled_date(params[:from].presence || params[:date])
      end_date = parse_scheduled_date(params[:to].presence || start_date)
      raise ArgumentError, "Elegí un período de hasta 93 días." if end_date < start_date || (end_date - start_date).to_i > 92
      return export_visits(start_date, end_date) if params[:view] == "visits"

      deliveries = current_company.deliveries.joins(:stop).where(stops: { scheduled_date: start_date..end_date })
      if params[:delivery_route_id].present?
        route = current_company.delivery_routes.find(params[:delivery_route_id])
        deliveries = deliveries.where(stops: { delivery_route_id: route.id })
      end
      deliveries = deliveries.includes(:customer, { attempted_stops: :deliveries }, stop: [ :deliveries, { delivery_route: [ :driver, :vehicle ] } ]).order("stops.scheduled_date", "deliveries.id")
      headers = [ "Código entrega", "Código cliente", "Remito", "Fecha original", "Fecha vigente", "Fecha efectiva", "Estado de la visita", "Resultado por remito", "Intentos", "Historial de visitas", "Motivo fallo", "Bultos", "Importe a cobrar", "Cobrado en parada (una vez)", "Cobros anteriores (una vez)", "Medio de pago", "Motivo cobro excepcional", "Repartidor", "Vehículo", "Observaciones", "ID parada" ]
      csv = CSV.generate(col_sep: ";", encoding: "UTF-8") do |out|
        out << headers
        deliveries.each do |delivery|
          stop = delivery.stop
          route = stop.delivery_route
          first = stop.deliveries.min_by(&:id)&.id == delivery.id
          visits = delivery.attempted_stops.to_a.sort_by { |visit| [ visit.scheduled_date, visit.id ] }
          # Una visita parcial puede conservar otros remitos vigentes: su cobro ya figura en esa fila.
          previous_collections = visits.reject { |visit| visit.id == stop.id || visit.collected_amount.nil? || visit.deliveries.any? }
            .map { |visit| "##{visit.id} #{visit.scheduled_date.iso8601}: #{visit.collected_amount.to_s('F')}" }.join(" / ")
          visit_status = stop.status == "rescheduled" ? "Reprogramación sin vínculo: revisar" : Stop::STATUS_LABELS.fetch(stop.status, stop.status)
          out << [ delivery.external_code, delivery.customer.external_code, delivery.remito_number,
            delivery.scheduled_date.iso8601, stop.scheduled_date.iso8601, stop.completed_at&.to_date&.iso8601,
            visit_status, "No registrado", visits.size,
            visits.map { |visit| "##{visit.id} #{visit.scheduled_date.iso8601} #{Stop::STATUS_LABELS.fetch(visit.status, visit.status)}" }.join(" / "),
            Stop::FAILURE_REASONS[stop.failure_reason],
            delivery.packages_count, delivery.amount_to_collect,
            first ? stop.collected_amount : nil, first ? previous_collections.presence : nil,
            first ? Stop::PAYMENT_METHODS[stop.payment_method] : nil, first ? stop.collection_exception_reason : nil,
            route&.driver&.name, route&.vehicle&.display_name,
            [ delivery.notes, stop.driver_notes ].compact_blank.join(" / "), stop.id ].map { |value| safe_csv(value) }
        end
      end
      send_data "\uFEFF#{csv}", filename: "resultados_entregas_#{start_date}_#{end_date}.csv", type: "text/csv; charset=utf-8"
    rescue ArgumentError, ActiveRecord::RecordNotFound => error
      redirect_to admin_deliveries_path(date: params[:date]), alert: error.message
    end

    private

    def export_visits(start_date, end_date)
      stops = current_company.stops.where(scheduled_date: start_date..end_date)
      if params[:delivery_route_id].present?
        route = current_company.delivery_routes.find(params[:delivery_route_id])
        stops = stops.where(delivery_route_id: route.id)
      end
      stops = stops.includes(:customer, :attempted_deliveries, :stop_product_lines, delivery_route: [ :driver, :vehicle ])
        .order(:scheduled_date, :id)
      headers = [ "Fecha de visita", "Fecha efectiva", "ID parada", "Código cliente", "Remitos vinculados", "Estado de la visita", "Motivo fallo", "Cobrado en visita", "Medio de pago", "Motivo cobro excepcional", "Repartidor", "Vehículo", "Observaciones" ]
      water_export = (!current_company.water_catalog_only? && current_company.water_enabled?) ||
        stops.where(catalog_only: false).where("water_planned_20l > 0 OR water_planned_12l > 0").exists?
      headers += [ "Llenos 20 L", "Vacíos 20 L", "Llenos 12 L", "Vacíos 12 L", "Saldo de agua entregada" ] if water_export
      catalog_export = current_company.water_catalog_only? || stops.where(catalog_only: true).exists?
      headers += [ "Productos entregados" ] if catalog_export
      csv = CSV.generate(col_sep: ";", encoding: "UTF-8") do |out|
        out << headers
        stops.each do |stop|
          route = stop.delivery_route
          row = [ stop.scheduled_date.iso8601, stop.completed_at&.to_date&.iso8601, stop.id,
            stop.customer.external_code, ([ stop.remito_number ] + stop.attempted_deliveries.map(&:remito_number)).compact_blank.uniq.join(" / "),
            Stop::STATUS_LABELS.fetch(stop.status, stop.status), Stop::FAILURE_REASONS[stop.failure_reason],
            stop.collected_amount, Stop::PAYMENT_METHODS[stop.payment_method], stop.collection_exception_reason, route&.driver&.name,
            route&.vehicle&.display_name, stop.driver_notes ]
          row += [ stop.water_delivered_20l, stop.water_returned_20l, stop.water_delivered_12l, stop.water_returned_12l, stop.water_delivered_balance ] if water_export
          if catalog_export
            products = stop.stop_product_lines.select { |line| line.delivered_quantity.positive? }
              .map { |line| "#{line.delivered_quantity} #{line.product_name}" }.join(" / ")
            row += [ products ]
          end
          out << row.map { |value| safe_csv(value) }
        end
      end
      send_data "\uFEFF#{csv}", filename: "visitas_cobros_#{start_date}_#{end_date}.csv", type: "text/csv; charset=utf-8"
    end

    def filtered_scope
      scope = current_company.deliveries
      if params[:q].present?
        term = "%#{ActiveRecord::Base.sanitize_sql_like(params[:q].to_s.strip)}%"
        scope = scope.joins(:customer).where(
          "deliveries.external_code ILIKE :q OR deliveries.remito_number ILIKE :q OR customers.external_code ILIKE :q OR customers.name ILIKE :q", q: term)
      end
      if params[:status].present?
        scope = case params[:status]
        when "unassigned" then scope.joins(:stop).where(stops: { delivery_route_id: nil })
        when "assigned" then scope.joins(:stop).where.not(stops: { delivery_route_id: nil })
        when "address_problem" then scope.joins(:customer).where.not(customers: { location_status: "confirmed" })
        when *Stop::STATUSES then scope.joins(:stop).where(stops: { status: params[:status] })
        else scope
        end
      end
      if params[:delivery_route_id].present?
        route = current_company.delivery_routes.find_by(id: params[:delivery_route_id])
        scope = scope.joins(:stop).where(stops: { delivery_route_id: route&.id })
      end
      if params[:driver_id].present?
        scope = scope.joins(stop: :delivery_route).where(delivery_routes: { driver_id: params[:driver_id] })
      end
      if params[:vehicle_id].present?
        scope = scope.joins(stop: :delivery_route).where(delivery_routes: { vehicle_id: params[:vehicle_id] })
      end
      scope
    end

    def safe_csv(value)
      return value if value.nil? || value.is_a?(Numeric)
      text = value.to_s
      text.match?(/\A[\s\uFEFF]*[=+\-@]/) ? "'#{text}" : text
    end
  end
end
