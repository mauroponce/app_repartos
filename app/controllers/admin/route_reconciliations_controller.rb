module Admin
  class RouteReconciliationsController < BaseController
    before_action :set_route, only: %i[show create]

    def index
      filters = request.query_parameters.slice("date", "from", "to", "driver_id", "route_id")
      if params[:route_id].present?
        route = current_company.delivery_routes.find(params[:route_id])
        redirect_to reconciliation_admin_delivery_route_path(route, filters.except("route_id"))
      elsif params[:from].present? || params[:to].present?
        redirect_to admin_reports_path(filters)
      else
        redirect_to admin_planning_path(filters)
      end
    end

    def show
      @stops = @route.stops.where.not(status: "skipped").includes(:customer, :stop_product_lines).ordered
      @reconciliation = @route.route_reconciliation
      @reconciliation_status = @route.reconciliation_status
      if current_company.water_delivery?
        if !@reconciliation && (current_company.load_control_mode != "off" || @route.route_load_movements.exists?)
          load = Water::RouteLoad.new(@route)
          @load_summary = load.summary
          @physical_summary = @load_summary.merge(products: Water::RouteLoad.physical_products(@load_summary.fetch(:products)))
        end
        @load_movements = @route.route_load_movements.includes(:actor, :product, :returnable_container_type).order(occurred_at: :desc, id: :desc) if @load_summary
        @load_warnings = current_company.sync_operations.where(delivery_route: @route, status: "applied")
          .where("jsonb_array_length(load_warnings) > 0").order(created_at: :desc) if @load_summary
        if @load_summary
          planned_ids = @load_summary.fetch(:products).map { |item| item[:id] }
          @load_products = current_company.products.where("deleted_at IS NULL OR id IN (?)", planned_ids).order(:position, :id)
        end
        @load_container_types = current_company.returnable_container_types.order(:name, :id) if @load_summary
        @delivered_products = Water::OperationalProductSummary.new(@stops).delivered
        @route_payments = current_company.water_payments.where(delivery_route: @route).order(:id).to_a
        @sales_total = Water::OperationalProductSummary.new(@stops).delivered_value
        @totals = {
          "cash" => @route_payments.select { |p| p.method == "cash" && p.source == "driver" && p.status == "confirmed" }.sum(&:amount),
          "transfer_confirmed" => @route_payments.select { |p| p.method == "transfer" && p.source == "driver" && p.status == "confirmed" }.sum(&:amount),
          "transfer_pending" => @route_payments.select { |p| p.method == "transfer" && p.source == "driver" && p.status == "pending" }.sum(&:amount),
          "office" => @route_payments.select { |p| p.source == "office" && p.status == "confirmed" }.sum(&:amount)
        }
        @collected_total = @totals.fetch("cash") + @totals.fetch("transfer_confirmed")
      else
        @totals = Stop::PAYMENT_METHODS.keys.index_with do |method|
          @stops.select { |stop| stop.payment_method == method }.sum { |stop| stop.collected_amount.to_d }
        end
        @collected_total = @stops.sum { |stop| stop.collected_amount.to_d }
        @delivered_balance = @stops.sum { |stop| stop.water_delivered_balance }
      end
      @expected_cash = @route.expected_cash
      @can_confirm = @reconciliation_status == :pending && @stops.all?(&:closed?)
    end

    def create
      current_company.with_lock do
        @route.with_lock do
          raise ArgumentError, "La ruta ya tiene una rendición confirmada." if @route.route_reconciliation
          raise ArgumentError, "Finalizá la ruta antes de rendir." unless @route.status == "completed"
          raise ArgumentError, "Esta ruta no requiere una rendición manual." unless @route.reconciliation_status == :pending
          stops = @route.stops.where.not(status: "skipped").to_a
          payments = current_company.water_payments.where(delivery_route: @route)
          if (stops.empty? && !payments.exists?) || stops.any? { |stop| !stop.closed? }
            raise ArgumentError, "Cerrá y sincronizá todas las visitas antes de rendir."
          end

          counted = BigDecimal(params[:counted_cash].to_s)
          raise ArgumentError, "Indicá el efectivo contado." if counted.negative?
          expected = @route.expected_cash
          difference = counted - expected
          reason = params[:reason].to_s.strip
          raise ArgumentError, "Indicá un motivo para la diferencia de efectivo." if difference != 0 && reason.blank?

          load_snapshot = {}
          if current_company.water_delivery? && (current_company.load_control_mode != "off" || @route.route_load_movements.exists?)
            confirmed = Water::RouteLoad.new(@route).physical_summary.as_json
            product_counts = params.fetch(:product_counts, ActionController::Parameters.new).to_unsafe_h
            container_counts = params.fetch(:container_counts, ActionController::Parameters.new).to_unsafe_h
            counted_products = confirmed.fetch("products").to_h do |row|
              [ row.fetch("id").to_s, parse_count!(product_counts[row.fetch("id").to_s]) ]
            end
            counted_containers = confirmed.fetch("containers").to_h do |row|
              [ row.fetch("id").to_s, parse_count!(container_counts[row.fetch("id").to_s]) ]
            end
            differences = confirmed.fetch("products").filter_map do |row|
              delta = counted_products.fetch(row.fetch("id").to_s) - row.fetch("available")
              { "item" => row.fetch("name"), "difference" => delta } unless delta.zero?
            end + confirmed.fetch("containers").filter_map do |row|
              delta = counted_containers.fetch(row.fetch("id").to_s) - row.fetch("expected")
              { "item" => row.fetch("name"), "difference" => delta } unless delta.zero?
            end
            load_reason = params[:load_reason].to_s.strip
            raise ArgumentError, "Indicá un motivo para la diferencia de mercadería o envases." if differences.any? && load_reason.blank?
            load_snapshot = { confirmed: confirmed, counted_products: counted_products,
              counted_containers: counted_containers, differences: differences, reason: load_reason.presence }
          end

          @route.create_route_reconciliation!(company: current_company, confirmed_by: current_user,
            expected_cash: expected, counted_cash: counted, difference: difference,
            collected_total: current_company.water_delivery? ?
              payments.where(source: "driver", status: "confirmed").sum(:amount) :
              stops.sum { |stop| stop.collected_amount.to_d },
            collections_snapshot: RouteReconciliation.snapshot_for(stops, route: @route),
            load_snapshot: load_snapshot,
            reason: reason.presence, confirmed_at: Time.current)
        end
      end
      DriverSync::BroadcastTrackingUpdate.after_commit(delivery_route: @route)
      if params[:return_to_planning] == "1"
        redirect_to admin_planning_path(date: @route.scheduled_date, selection: "route:#{@route.id}", view: params[:view]), notice: "Rendición confirmada."
      elsif params[:return_to_tracking] == "1"
        redirect_to admin_tracking_path(params.permit(:date, :driver_id, :search, :visit_status).to_h), notice: "Rendición confirmada."
      else
        redirect_to reconciliation_admin_delivery_route_path(@route), notice: "Rendición confirmada."
      end
    rescue ArgumentError, ActiveRecord::RecordInvalid => e
      redirect_to reconciliation_admin_delivery_route_path(@route, params.permit(:date, :driver_id, :search, :visit_status, :view, :return_to_tracking, :return_to_planning).to_h), alert: e.message
    end

    private

    def parse_count!(raw)
      value = Integer(raw.to_s, 10)
      raise ArgumentError, "Ingresá las cantidades físicas recibidas." if value.negative?
      value
    rescue ArgumentError, TypeError
      raise ArgumentError, "Ingresá las cantidades físicas recibidas."
    end

    def set_route
      @route = current_company.delivery_routes.includes(:driver).find(params[:id])
    end
  end
end
