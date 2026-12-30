module Admin
  class HistoryController < BaseController
    PAYMENT_METHOD_LABELS = Stop::PAYMENT_METHODS.merge("unspecified" => "Sin especificar", "transfer_pending" => "Transferencias a revisar").freeze

    helper_method :format_company_time, :payment_method_label

    def legacy
      target = params[:from].present? || params[:to].present? || params[:route_id].present? ? :admin_reports_path : :admin_tracking_path
      redirect_to public_send(target, request.query_parameters.slice("date", "from", "to", "driver_id", "route_id"))
    end

    def index
      @today = Date.current
      @from_date = parse_optional_date(params[:from])
      @to_date = parse_optional_date(params[:to])
      if @from_date.present? && @to_date.present? && @from_date > @to_date
        @from_date, @to_date = @to_date, @from_date
      end

      @from_param = @from_date&.iso8601
      @to_param = @to_date&.iso8601
      @driver_id = params[:driver_id].presence
      @filters_active = @from_date.present? || @to_date.present? || @driver_id.present?

      @drivers = current_company.drivers.order(:name)

      historical_base = current_company.delivery_routes
        .active
        .where("scheduled_date < :today OR status = 'completed'", today: @today)

      if params[:route_id].present?
        @selected_route = current_company.delivery_routes.active
          .includes(
            :driver,
            :vehicle,
            :water_payments,
            :delivery_route_events,
            { incidents: { stop: :customer } },
            stops: [
              { customer: :locality },
              :closed_by,
              :attempted_deliveries,
              :water_payments,
              { stop_product_lines: :product },
              { stop_evidences: { file_attachment: :blob } }
            ]
          )
          .find(params[:route_id])
        @selected_route_summary = summarize_stops(@selected_route.stops, route: @selected_route)

        if turbo_frame_request_id == "drawer"
          render partial: "route_drawer", locals: { route: @selected_route, summary: @selected_route_summary }
          return
        end
      end

      filtered_scope = historical_base
      filtered_scope = filtered_scope.where("scheduled_date >= ?", @from_date) if @from_date.present?
      filtered_scope = filtered_scope.where("scheduled_date <= ?", @to_date) if @to_date.present?
      filtered_scope = filtered_scope.where(driver_id: @driver_id.to_i) if @driver_id.present?

      routes_count = filtered_scope.count
      @page = [ params[:page].to_i, 1 ].max
      @total_pages = [ (routes_count / 100.0).ceil, 1 ].max
      @routes = filtered_scope
        .includes(:driver, :vehicle, :route_reconciliation, :water_payments, stops: [ { customer: :locality }, :water_payments, { stop_product_lines: :product }, { stop_evidences: { file_attachment: :blob } } ])
        .order(scheduled_date: :desc, departure_time: :desc, id: :desc)
        .limit(100).offset((@page - 1) * 100).to_a

      @route_summaries = @routes.index_with { |route| summarize_stops(route.stops, route: route) }.transform_keys(&:id)
      @period_summary = summarize_period(filtered_scope).merge(routes_count: routes_count)
      if current_company.water_delivery?
        @product_sales = product_sales(filtered_scope)
      end
    end

    private

    def parse_optional_date(raw)
      return nil if raw.blank?

      Date.parse(raw.to_s)
    rescue ArgumentError
      nil
    end

    def summarize_period(routes)
      stops = current_company.stops.where(delivery_route_id: routes.select(:id)).where.not(status: "skipped")
      counts = stops.group(:status).count
      summary = {
        total_stops: counts.values.sum,
        visited: counts.fetch("visited", 0), delivered: counts.fetch("delivered", 0), no_purchase: counts.fetch("no_purchase", 0),
        partially_delivered: counts.fetch("partially_delivered", 0),
        not_delivered: counts.fetch("not_delivered", 0), rescheduled: counts.fetch("rescheduled", 0),
        pending: counts.fetch("pending", 0), amount_to_collect: stops.sum(:amount_to_collect)
      }
      if current_company.water_delivery?
        payments = current_company.water_payments.where(delivery_route_id: routes.select(:id), source: "driver")
        grouped = payments.group(:method, :status).sum(:amount)
        by_method = {
          "cash" => grouped.fetch([ "cash", "confirmed" ], 0.to_d),
          "transfer" => grouped.fetch([ "transfer", "confirmed" ], 0.to_d),
          "transfer_pending" => grouped.fetch([ "transfer", "pending" ], 0.to_d)
        }
        summary[:attended] = counts.fetch("visited", 0) + counts.fetch("delivered", 0) + counts.fetch("partially_delivered", 0) + counts.fetch("no_purchase", 0)
        summary[:pending_transfers] = by_method["transfer_pending"]
        summary[:sales_total] = Water::ProductSales.new(company: current_company, stops: stops).total
        summary[:collected_total] = by_method["cash"] + by_method["transfer"]
      else
        by_method = Hash.new(0.to_d)
        stops.where("collected_amount > 0").group(:payment_method).sum(:collected_amount).each do |method, amount|
          by_method[Stop::PAYMENT_METHODS.key?(method) ? method : "unspecified"] += amount
        end
        summary[:collected_total] = stops.sum(:collected_amount)
      end
      by_method = by_method.except("transfer_pending") if current_company.water_delivery?
      summary[:collected_by_method] = by_method.select { |_, total| total.positive? }
      summary
    end

    def product_sales(routes)
      stops = current_company.stops.where(delivery_route_id: routes.select(:id))
      Water::ProductSales.new(company: current_company, stops: stops).grouped
    end

    def summarize_stops(stops, route: nil)
      operational = stops.reject { |s| s.status == "skipped" }
      if current_company.water_delivery?
        payments = route ? route.water_payments.select { |payment| payment.source == "driver" } :
          operational.flat_map(&:water_payments).select { |payment| payment.source == "driver" }
        by_method = {
          "cash" => payments.select { |p| p.method == "cash" && p.status == "confirmed" }.sum(&:amount),
          "transfer" => payments.select { |p| p.method == "transfer" && p.status == "confirmed" }.sum(&:amount),
          "transfer_pending" => payments.select { |p| p.method == "transfer" && p.status == "pending" }.sum(&:amount)
        }
        return {
          total_stops: operational.size,
          visited: operational.count { |s| s.status == "visited" },
          delivered: operational.count { |s| s.status == "delivered" },
          no_purchase: operational.count { |s| s.status == "no_purchase" },
          partially_delivered: operational.count { |s| s.status == "partially_delivered" },
          not_delivered: operational.count { |s| s.status == "not_delivered" },
          rescheduled: operational.count { |s| s.status == "rescheduled" },
          pending: operational.count { |s| s.status == "pending" },
          amount_to_collect: operational.sum { |s| s.amount_to_collect.to_d },
          collected_total: by_method["cash"] + by_method["transfer"],
          collected_by_method: by_method.select { |_, total| total.positive? }
        }
      end
      by_method = PAYMENT_METHOD_LABELS.keys.index_with { 0.to_d }

      operational.each do |stop|
        amount = stop.collected_amount.to_d
        next unless amount.positive?

        method_key = Stop::PAYMENT_METHODS.key?(stop.payment_method) ? stop.payment_method : "unspecified"
        by_method[method_key] += amount
      end

      {
        total_stops: operational.size,
        visited: operational.count { |s| s.status == "visited" },
        delivered: operational.count { |s| s.status == "delivered" },
        partially_delivered: operational.count { |s| s.status == "partially_delivered" },
        not_delivered: operational.count { |s| s.status == "not_delivered" },
        rescheduled: operational.count { |s| s.status == "rescheduled" },
        pending: operational.count { |s| s.status == "pending" },
        amount_to_collect: operational.sum { |s| s.amount_to_collect.to_d },
        collected_total: operational.sum { |s| s.collected_amount.to_d },
        collected_by_method: by_method.select { |_, total| total.positive? }
      }
    end

    def payment_method_label(key)
      PAYMENT_METHOD_LABELS[key] || key.to_s
    end

    def format_company_time(timestamp)
      return nil if timestamp.blank?

      timestamp.in_time_zone(Company::BUENOS_AIRES_TIME_ZONE).strftime("%H:%M")
    rescue ArgumentError
      timestamp.strftime("%H:%M")
    end
  end
end
