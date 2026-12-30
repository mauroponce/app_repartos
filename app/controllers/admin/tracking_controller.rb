module Admin
  class TrackingController < BaseController
    helper_method :format_company_time

    def show
      @date = parse_scheduled_date(params[:date])
      redirect_to admin_planning_path(date: @date, driver_id: params[:driver_id],
        route_id: params[:route_id], search: params[:search], visit_status: params[:visit_status]),
        status: :see_other
      return

      if params[:view] == "map"
        redirect_to admin_planning_path(date: @date, tab: (params[:map_tab] == "driver" ? "driver" : "all"), driver_id: params[:driver_id])
        return
      end
      @view = params[:view] == "map" ? "map" : "table"
      @map_tab = params[:map_tab] == "driver" ? "driver" : "all"
      @driver_id = params[:driver_id].presence

      all_routes = current_company.delivery_routes
        .for_date(@date)
        .active
        .includes(
          :company,
          :driver,
          :vehicle,
          :incidents,
          :route_reconciliation,
          :water_payments,
          stops: [
            { customer: :locality },
            :closed_by,
            :incidents,
            :water_payments,
            :water_account_entries,
            { stop_product_lines: :product },
            :sync_operations,
            :water_closure_corrections,
            { stop_evidences: { file_attachment: :blob } }
          ]
        )
        .order(:departure_time, :created_at, :id)
        .to_a

      @drivers = current_company.drivers.where(id: all_routes.filter_map(&:driver_id).uniq).order(:name)
      @driver_stop_counts = all_routes.group_by(&:driver_id).transform_values do |routes|
        routes.sum { |route| route.stops.count { |stop| stop.status != "skipped" } }
      end
      driver_ids = @drivers.map(&:id)
      @driver_id = if @driver_id.to_s.match?(/\A\d+\z/) && driver_ids.include?(@driver_id.to_i)
        @driver_id.to_i.to_s
      end
      if @view == "map"
        @driver_id = nil if @map_tab == "all"
        @driver_id ||= @drivers.first&.id&.to_s if @map_tab == "driver"
      end
      @total_stops_count = all_routes.sum { |route| route.stops.count { |stop| stop.status != "skipped" } }
      @published_routes_count = all_routes.count { |route| route.status != "draft" }
      @routes = if @view == "map" && @map_tab == "driver"
        @driver_id.present? ? all_routes.select { |route| route.driver_id == @driver_id.to_i } : []
      elsif @driver_id.present?
        all_routes.select { |route| route.driver_id == @driver_id.to_i }
      else
        all_routes
      end
      @revisit_routes = all_routes.select { |route| route.driver_id.present? && route.status.in?(%w[published in_progress]) }
      @stop_rows = @routes.flat_map do |route|
        route.stops.reject { |stop| stop.status == "skipped" }.map { |stop| [ route, stop ] }
      end.sort_by do |route, stop|
        arrival_time = arrival_sort_value(stop)
        [
          arrival_time ? 0 : 1,
          arrival_time || "24:00",
          route.departure_time,
          stop.position,
          stop.id
        ]
      end

      @search = params[:search].to_s.strip
      @visit_status = Stop::STATUS_LABELS.key?(params[:visit_status]) ? params[:visit_status] : nil
      if @search.present?
        query = @search.downcase
        @stop_rows.select! { |_, stop| [ stop.customer.display_name, stop.customer.full_address ].any? { |value| value.to_s.downcase.include?(query) } }
      end
      @stop_rows.select! { |_, stop| stop.status == @visit_status } if @visit_status
      @revisit_history = current_company.sync_operations.where(action: "postpone_stop", status: "applied", stop_id: @stop_rows.map { |_, stop| stop.id })
        .includes(:user).order(:processed_at, :id).group_by(&:stop_id)

      @day_totals = DeliveryRoute.build_day_totals(@routes)
      @day_open_incidents_count = current_company.incidents.active_cases.where(scheduled_date: @date).count
      @rejected_sync_operations = current_company.sync_operations
        .joins(:delivery_route)
        .where(delivery_routes: { scheduled_date: @date })
        .where(status: %w[rejected conflict], resolved_at: nil)
        .includes(:user, :stop).order(created_at: :desc).limit(10)
      @map_payload = build_map_payload
    end

    private

    def arrival_sort_value(stop)
      return stop.postponement_time || "23:59" if stop.pending_revisit?

      eta = stop.estimated_arrival_time.to_s
      return eta if eta.match?(/\A(?:[01]\d|2[0-3]):[0-5]\d\z/)

      case stop.time_window_mode.presence || "any"
      when "preferred"
        stop.preferred_time&.strftime("%H:%M")
      when "window"
        stop.window_start&.strftime("%H:%M")
      when "morning"
        "09:00"
      when "afternoon"
        "14:00"
      end
    end

    def build_map_payload
      {
        center: current_company.map_center_coordinates,
        depot: current_company.depot_coordinates ? {
          lat: current_company.depot_latitude.to_f,
          lon: current_company.depot_longitude.to_f,
          label: "Depósito · #{current_company.name}"
        } : nil,
        routes: @routes.map do |route|
          {
            id: route.id,
            name: route.display_name,
            color: route.driver_color,
            status: route.status,
            origin_type: route.origin_type,
            return_to_depot: route.return_to_depot,
            stops: route.stops.filter_map do |stop|
              next if stop.status == "skipped" || !stop.customer.located?

              {
                id: stop.id,
                position: stop.position,
                name: stop.customer.display_name,
                address: stop.customer.full_address,
                status: stop.status,
                time_window: stop.effective_time_window_label,
                eta: stop.estimated_arrival_time,
                out_of_window: stop.out_of_window,
                lat: stop.customer.latitude.to_f,
                lon: stop.customer.longitude.to_f
              }
            end
          }
        end
      }
    end

    def format_company_time(timestamp)
      return nil if timestamp.blank?

      timestamp.in_time_zone(Company::BUENOS_AIRES_TIME_ZONE).strftime("%H:%M")
    rescue ArgumentError
      timestamp.strftime("%H:%M")
    end
  end
end
