module Admin
  class PlanningController < BaseController
    def show
      @date = parse_scheduled_date(params[:date])

      today = Time.current.in_time_zone(current_company.time_zone).to_date
      @operational_today = today
      if params[:history] == "pending"
        load_historical_pending(today)
        return render :historical_pending
      end
      @past_day = @date < today
      @historical_pending_count = current_company.stops.where(status: "pending").where("scheduled_date < ?", today).count if @date == today
      if @date >= today
        if @date == Time.current.in_time_zone(current_company.time_zone).to_date
          if !current_company.delivery_routes.for_date(@date).exists? &&
              (current_company.stops.for_date(@date).unassigned.exists? || current_company.customer_schedules.active.for_weekday(@date.cwday).exists?)
            Planning::PrepareDay.new(company: current_company, scheduled_date: @date).call
          end
        else
          Planning::MaterializeDayStops.new(company: current_company, scheduled_date: @date).call
        end
        unassign_inactive_driver_routes! unless current_company.water_delivery?
      end

      @routes = load_day_routes
      if !current_company.water_delivery? && @date >= today && @routes.select { |r| r.driver_id.present? && r.editable? }.group_by(&:driver_id).any? { |_, list| list.size > 1 }
        Planning::ConsolidateDriverRoutes.new(company: current_company, scheduled_date: @date).call
        @routes = load_day_routes
      end

      @unassigned_stops = current_company.stops
        .for_date(@date)
        .unassigned.where(status: "pending")
        .includes(:company, :deliveries, :stop_product_lines, :water_usual_driver, :sync_operations, :water_closure_corrections, :incidents, customer: [ :locality, :usual_driver ])
        .order(:id)
        .to_a

      @skipped_stops = current_company.stops
        .for_date(@date)
        .where(status: "skipped")
        .includes(customer: :locality)
        .order(:id)

      @active_drivers = current_company.active_drivers.includes(:usual_vehicle).order(:name).to_a

      selection = params[:selection].to_s
      selected_route_param = selection.start_with?("route:") ? selection.delete_prefix("route:") : params[:route_id]
      selected_driver_param = selection.start_with?("driver:") ? selection.delete_prefix("driver:") : params[:driver_id]

      @panel_tab = if params[:tab] == "all"
        "all"
      elsif params[:tab] == "driver" || selected_route_param.present? || selected_driver_param.present?
        "driver"
      else
        "all"
      end

      if selected_route_param.present?
        @selected_route = @routes.find { |r| r.id == selected_route_param.to_i }
        @selected_driver = @selected_route&.driver
      elsif selected_driver_param.present?
        @selected_driver = current_company.drivers.find_by(id: selected_driver_param)
        @selected_route = @routes.find { |r| r.driver_id == @selected_driver&.id }
      else
        @selected_route = @routes.first
        @selected_driver = @selected_route&.driver || @active_drivers.first
        @selected_route ||= @routes.find { |r| r.driver_id == @selected_driver&.id } if @selected_driver
      end
      @panel_tab = "all" if @panel_tab == "driver" && @selected_route.nil? && @selected_driver.nil?

      @drivers = @active_drivers.dup
      if @selected_route&.driver && @drivers.none? { |d| d.id == @selected_route.driver_id }
        @drivers << @selected_route.driver
      end


      @absences = current_company.driver_absences.covering_date(@date).includes(:driver, :replacement_driver)
      @uncovered_absences = @absences.select do |absence|
        replacement = absence.replacement_driver
        replacement.nil? || !replacement.active? || !replacement.works_on?(@date)
      end
      pending_operations = current_company.sync_operations.where(status: %w[rejected conflict], resolved_at: nil)
      pending_operations = pending_operations.or(current_company.sync_operations.where(id:
        SyncOperationEvidence.where(company: current_company).pending_receipts.select(:sync_operation_id)))
      @pending_sync_operations_count = pending_operations.count
      @rejected_sync_operations = pending_operations.includes(:user, stop: :customer).order(created_at: :desc).limit(5)
      @driver_entries = build_driver_entries
      @assign_target_options = @past_day ? [] : build_assign_target_options
      @assign_targets = @assign_target_options.map do |label, value|
        driver = value.start_with?("route:") ? @routes.find { |route| route.id == value.delete_prefix("route:").to_i }&.driver :
          @active_drivers.find { |candidate| candidate.id == value.delete_prefix("driver:").to_i }
        { label: label, value: value, color: driver&.color }
      end

      assigned_stops = @routes.flat_map { |r| @past_day ? r.stops : r.stops.reject { |s| s.status == "skipped" } }
      historical_unassigned = @past_day ? current_company.stops.for_date(@date).where(delivery_route_id: nil).where.not(status: "pending").includes(customer: :locality).to_a : []
      all_day_stops = assigned_stops + @unassigned_stops + historical_unassigned
      @total_stops_count = all_day_stops.size
      if @past_day
        @historical_stats = {
          planned: all_day_stops.size,
          completed: all_day_stops.count { |stop| %w[visited delivered no_purchase partially_delivered not_delivered].include?(stop.status) && stop.completed_at&.in_time_zone(current_company.time_zone)&.to_date == @date },
          pending: all_day_stops.count { |stop| stop.status == "pending" },
          rescheduled: all_day_stops.count { |stop| stop.status == "rescheduled" },
          skipped: all_day_stops.count { |stop| stop.status == "skipped" }
        }
        @historical_stats[:compliance] = @historical_stats[:planned].positive? ? (100.0 * @historical_stats[:completed] / @historical_stats[:planned]).round : 0
        if current_company.water_delivery?
          lines = StopProductLine.where(stop_id: all_day_stops.map(&:id), operational: true).where("delivered_quantity > 0")
          @historical_stats[:sales] = lines.where(unit_price: nil).exists? ? nil : lines.sum("delivered_quantity * unit_price")
        end
      end
      @total_deliveries_count = current_company.uses_remitos? ? current_company.deliveries.for_visit_date(@date).count : 0
      @publication_errors = Planning::PublicationReadiness.new(@routes.select { |route| route.status == "draft" && !route.empty_draft_without_operations? }).errors_by_route
      @blocked_routes = @publication_errors.select { |_, errors| errors.any? }

      @visible_routes = @panel_tab == "driver" ? (@selected_route ? [ @selected_route ] : []) : @routes
      @visible_unassigned_stops = @panel_tab == "all" ? @unassigned_stops + historical_unassigned : []
      @day_totals = DeliveryRoute.build_day_totals(@routes)
      @route_totals = DeliveryRoute.build_day_totals(@visible_routes) if @panel_tab == "driver" && @selected_route
      @indicator_unassigned = @panel_tab == "all" && params[:visit_status] == "unassigned"
      @indicator_totals = @indicator_unassigned ? nil : (@panel_tab == "driver" ? (@route_totals || DeliveryRoute.build_day_totals([])) : @day_totals)
      @indicator_stops = @indicator_unassigned ? @unassigned_stops :
        (@panel_tab == "driver" ? @visible_routes : @routes).flat_map { |route| route.stops.reject { |stop| stop.status == "skipped" } }
      @indicator_total_visits = @indicator_stops.size + (@panel_tab == "all" && !@indicator_unassigned ? @unassigned_stops.size : 0)
      @indicator_sales_count = @indicator_stops.count do |stop|
        stop.closed? && stop.stop_product_lines.any? { |line| line.operational? && line.delivered_quantity.positive? }
      end if current_company.water_delivery? && @date <= today
      @pending_day_transfers_count = if current_company.water_delivery?
        @routes.flat_map(&:water_payments).count { |payment| payment.source == "driver" && payment.method == "transfer" && payment.status == "pending" }
      else
        0
      end
      @independent_collections_amount = @routes.flat_map(&:water_payments).sum do |payment|
        payment.source == "driver" && payment.stop_id.nil? && payment.status == "confirmed" ? payment.amount : 0
      end if current_company.water_delivery?
      @stop_rows = @visible_routes.flat_map do |route|
        (@past_day ? route.stops : route.stops.reject { |stop| stop.status == "skipped" }).map { |stop| [ route, stop ] }
      end.sort_by { |route, stop| [ route.departure_time.to_s, stop.position, stop.id ] }
      @revisit_routes = @routes.select { |route| route.driver&.active? && route.status.in?(%w[published in_progress]) && @absences.none? { |absence| absence.driver_id == route.driver_id } }
      @revisit_history = current_company.sync_operations.where(action: "postpone_stop", status: "applied", stop_id: @stop_rows.map { |_, stop| stop.id })
        .includes(:user).order(:processed_at, :id).group_by(&:stop_id)
      @day_open_incidents_count = current_company.incidents.active_cases.where(scheduled_date: @date).count

      @map_payload = build_map_payload
    end

    def auto_plan
      date = parse_scheduled_date(params[:date])
      if date < Time.current.in_time_zone(current_company.time_zone).to_date
        redirect_to admin_planning_path(date: date), alert: "Las jornadas históricas no se distribuyen automáticamente."
        return
      end
      Planning::MaterializeDayStops.new(company: current_company, scheduled_date: date).call
      routes = Routing::ClusterPlanner.new(company: current_company, scheduled_date: date, include_manual: true).call
      routes = current_company.delivery_routes.for_date(date).where(status: "draft").to_a if routes.empty?
      Planning::RefreshRoutes.call(routes: routes)

      if routes.any?
        redirect_to admin_planning_path(date: date, tab: "all"), notice: "Se distribuyeron las visitas disponibles."
      else
        redirect_to admin_planning_path(date: date, tab: "all"),
          alert: "No se pudieron armar rutas automáticas. Verificá que haya paradas pendientes y repartidores activos disponibles."
      end
    end

    private

    def load_historical_pending(today)
      @historical_stops = current_company.stops.where(status: "pending").where("scheduled_date < ?", today)
        .includes(:stop_product_lines, { customer: :locality }, { delivery_route: :driver })
      if params[:date].present?
        date = Date.iso8601(params[:date]) rescue nil
        @historical_stops = @historical_stops.where(scheduled_date: date) if date
      end
      @historical_stops = @historical_stops.where(delivery_routes: { driver_id: params[:driver_id] })
        .joins(:delivery_route) if params[:driver_id].present?
      if params[:search].present?
        term = "%#{ActiveRecord::Base.sanitize_sql_like(params[:search].to_s.strip)}%"
        @historical_stops = @historical_stops.joins(:customer).where("customers.name ILIKE :q OR customers.street ILIKE :q", q: term)
      end
      @historical_stops = @historical_stops.order(:scheduled_date, :id).limit(200).to_a
      @historical_total_count = current_company.stops.where(status: "pending").where("scheduled_date < ?", today).count
      @historical_drivers = current_company.drivers.order(:name)
    end

    def unassign_inactive_driver_routes!
      current_company.delivery_routes
        .for_date(@date)
        .active
        .where(status: %w[draft published in_progress])
        .joins(:driver)
        .where(users: { active: false })
        .includes(:stops)
        .find_each do |route|
          ActiveRecord::Base.transaction do
            stop_ids = route.stops.pluck(:id).sort
            route.stops.where(id: stop_ids).order(:id).each(&:lock!)
            route.lock!
            next unless route.stops.pluck(:id).sort == stop_ids && %w[draft published in_progress].include?(route.status)
            has_closed = route.stops.any?(&:closed?)
            route.stops.where(status: "pending").update_all(
              delivery_route_id: nil,
              assignment_locked: false,
              position: 0,
              estimated_arrival_time: nil,
              out_of_window: false
            )
            route.update!(status: "cancelled", driver_id: nil) unless has_closed
          end
        end
    end

    def load_day_routes
      routes = current_company.delivery_routes.for_date(@date)
      routes = routes.active unless @past_day
      routes
        .includes(:company, :driver, :vehicle, :route_reconciliation, :water_payments, :route_load_movements, :delivery_route_events, :sync_operations, :incidents,
          stops: [ :company, { customer: :locality }, :closed_by, :incidents, :water_payments,
            :water_account_entries, { stop_product_lines: :product }, :sync_operations,
            :water_closure_corrections, { stop_evidences: { file_attachment: :blob } }, :deliveries ])
        .order(:created_at, :id)
        .to_a
    end

    def build_driver_entries
      entries = @routes.map do |route|
        driver = route.driver
        label = driver ? driver.name : route.display_name
        { route: route, driver: driver, label: label }
      end

      routed_driver_ids = @routes.filter_map(&:driver_id).to_set
      @active_drivers.each do |driver|
        next if routed_driver_ids.include?(driver.id)
        entries << { route: nil, driver: driver, label: driver.name }
      end
      entries
    end

    def build_assign_target_options
      editable_routes = @routes.select { |route| (route.editable? || route.status == "in_progress") && (route.driver.nil? || route.driver.active?) && !@absences.any? { |absence| absence.driver_id == route.driver_id } }
      options = editable_routes.map do |route|
        label = route.driver ? route.driver.name : route.display_name
        [ label, "route:#{route.id}" ]
      end

      routed_driver_ids = @routes.filter_map(&:driver_id).to_set
      @active_drivers.each do |driver|
        next if routed_driver_ids.include?(driver.id) || @absences.any? { |absence| absence.driver_id == driver.id }
        options << [ driver.name, "driver:#{driver.id}" ]
      end
      options
    end

    def build_map_payload
      visible_routes = if @panel_tab == "driver"
        @selected_route ? [ @selected_route ] : []
      else
        @routes
      end

      {
        center: current_company.map_center_coordinates,
        depot: current_company.depot_coordinates ? {
          lat: current_company.depot_latitude.to_f,
          lon: current_company.depot_longitude.to_f,
          label: "Depósito · #{current_company.name}"
        } : nil,
        selected_route_id: @panel_tab == "driver" ? @selected_route&.id : nil,
        routes: visible_routes.map do |route|
          {
            id: route.id,
            name: route.display_name,
            color: route.driver_color,
            status: route.status,
            origin_type: route.origin_type,
            return_to_depot: route.return_to_depot,
            stops: route.stops.each_with_index.map do |stop, index|
              next unless stop.customer.located?
              {
                id: stop.id,
                position: stop.position,
                number: index + 1,
                name: stop.customer.display_name,
                address: stop.customer.full_address,
                location_status: stop.customer.location_status,
                status: stop.status,
                time_window: stop.time_window_mode == "any" ? nil : stop.effective_time_window_label,
                eta: stop.estimated_arrival_time,
                assignment: map_assignment(stop, route),
                details: map_stop_details(stop),
                out_of_window: stop.out_of_window,
                lat: stop.customer.latitude.to_f,
                lon: stop.customer.longitude.to_f
              }
            end.compact
          }
        end,
        unassigned: (@panel_tab == "all" ? @unassigned_stops : []).filter_map do |stop|
          next unless stop.customer.located?
          {
            id: stop.id,
            status: stop.status,
            name: stop.customer.display_name,
            address: stop.customer.full_address,
            location_status: stop.customer.location_status,
            time_window: stop.time_window_mode == "any" ? nil : stop.effective_time_window_label,
            usual_driver: stop.planning_usual_driver&.name,
            assignment: map_assignment(stop, nil),
            details: map_stop_details(stop),
            lat: stop.customer.latitude.to_f,
            lon: stop.customer.longitude.to_f
          }
        end
      }
    end

    def map_stop_details(stop)
      merchandise = if current_company.water_delivery?
        quantity = stop.closed? ? :delivered_quantity : :planned_quantity
        stop.stop_product_lines.filter_map do |line|
          count = line.public_send(quantity)
          "#{count} × #{line.product_name}" if line.operational? && count.positive?
        end.join(" · ")
      else
        stop.merchandise_summary.presence || ("#{stop.packages_count} bultos" if stop.packages_count.present?)
      end

      {
        merchandise: merchandise.presence,
        remito: stop.remito_number,
        notes: stop.notes,
        failure_reason: Stop::FAILURE_REASONS[stop.failure_reason]
      }
    end

    def map_assignment(stop, route)
      editable = stop.status == "pending" && (route.nil? || route.editable? || route.status == "in_progress")
      reschedule_incident = stop.incidents.to_a.find(&:can_reschedule?)
      revisit_targets = stop.pending_revisit? ? @revisit_routes.map { |candidate| { label: candidate.display_name, value: "route:#{candidate.id}", color: candidate.driver_color } } : []
      current_target = route ? [ { label: route.display_name, value: "route:#{route.id}", color: route.driver_color } ] : []
      {
        current: route ? "route:#{route.id}" : "",
        driver: route&.driver&.name || "Sin asignar",
        color: route&.driver_color,
        editable: editable,
        can_skip: stop.status == "pending" && (route.nil? || route.editable?),
        targets: editable ? (@assign_targets + revisit_targets + current_target).uniq { |target| target[:value] } : [],
        from_tracking: stop.pending_revisit?,
        url: assign_admin_stop_path(stop),
        edit_url: edit_admin_stop_path(stop),
        skip_url: skip_admin_stop_path(stop),
        incident_url: (new_admin_incident_path(date: stop.scheduled_date, delivery_route_id: route.id, stop_id: stop.id, return_to: "planning") if route&.status.in?(%w[published in_progress completed])),
        reschedule_url: (reschedule_form_admin_incident_path(reschedule_incident) if reschedule_incident),
        correction_url: correction_admin_stop_path(stop)
      }
    end
  end
end
