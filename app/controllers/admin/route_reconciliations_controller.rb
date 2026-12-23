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
        redirect_to admin_tracking_path(filters)
      end
    end

    def show
      @stops = @route.stops.where.not(status: "skipped").includes(:customer, :stop_product_lines).ordered
      if current_company.water_delivery?
        stop_ids = @stops.map(&:id)
        @delivered_products = Water::OperationalProductSummary.new(@stops).delivered
        @container_totals = current_company.water_container_movements.where(stop_id: stop_ids)
          .includes(:returnable_container_type).to_a.group_by(&:returnable_container_type).map do |type, movements|
            { name: type&.name || "Envase sin identificar", delta: movements.sum(&:delta) }
          end.sort_by { |item| item[:name].downcase }
        @route_payments = current_company.water_payments.where(stop_id: stop_ids).order(:id).to_a
        @sales_total = current_company.water_account_entries.where(stop_id: stop_ids, kind: %w[sale adjustment]).sum(:amount)
        @totals = {
          "cash" => @route_payments.select { |p| p.method == "cash" && p.source == "driver" && p.status == "confirmed" }.sum(&:amount),
          "transfer_confirmed" => @route_payments.select { |p| p.method == "transfer" && p.source == "driver" && p.status == "confirmed" }.sum(&:amount),
          "transfer_pending" => @route_payments.select { |p| p.method == "transfer" && p.source == "driver" && p.status == "pending" }.sum(&:amount),
          "office" => @route_payments.select { |p| p.source == "office" && p.status == "confirmed" }.sum(&:amount)
        }
        @collected_total = @totals.fetch("cash") + @totals.fetch("transfer_confirmed")
        @expected_cash = @totals.fetch("cash")
      else
        @totals = Stop::PAYMENT_METHODS.keys.index_with do |method|
          @stops.select { |stop| stop.payment_method == method }.sum { |stop| stop.collected_amount.to_d }
        end
        @collected_total = @stops.sum { |stop| stop.collected_amount.to_d }
        @expected_cash = @totals.fetch("cash")
        @delivered_balance = @stops.sum { |stop| stop.water_delivered_balance }
      end
      @can_confirm = @stops.any? && @stops.all?(&:closed?)
      @reconciliation = @route.route_reconciliation
    end

    def create
      @route.with_lock do
        raise ArgumentError, "La ruta ya tiene una rendición confirmada." if @route.route_reconciliation
        stops = @route.stops.where.not(status: "skipped").to_a
        raise ArgumentError, "Cerrá y sincronizá todas las visitas antes de rendir." if stops.empty? || stops.any? { |stop| !stop.closed? }

        counted = BigDecimal(params[:counted_cash].to_s)
        raise ArgumentError, "Indicá el efectivo contado." if counted.negative?
        expected = if current_company.water_delivery?
          current_company.water_payments.where(stop_id: stops.map(&:id), method: "cash", source: "driver", status: "confirmed").sum(:amount)
        else
          stops.select { |stop| stop.payment_method == "cash" }.sum { |stop| stop.collected_amount.to_d }
        end
        difference = counted - expected
        reason = params[:reason].to_s.strip
        raise ArgumentError, "Indicá un motivo para la diferencia de efectivo." if difference != 0 && reason.blank?

        @route.create_route_reconciliation!(company: current_company, confirmed_by: current_user,
          expected_cash: expected, counted_cash: counted, difference: difference,
          collected_total: current_company.water_delivery? ?
            current_company.water_payments.where(stop_id: stops.map(&:id), source: "driver", status: "confirmed").sum(:amount) :
            stops.sum { |stop| stop.collected_amount.to_d },
          collections_snapshot: RouteReconciliation.snapshot_for(stops),
          reason: reason.presence, confirmed_at: Time.current)
      end
      DriverSync::BroadcastTrackingUpdate.after_commit(delivery_route: @route)
      if params[:return_to_tracking] == "1"
        redirect_to admin_tracking_path(params.permit(:date, :driver_id, :search, :visit_status).to_h), notice: "Rendición confirmada."
      else
        redirect_to reconciliation_admin_delivery_route_path(@route), notice: "Rendición confirmada."
      end
    rescue ArgumentError, ActiveRecord::RecordInvalid => e
      redirect_to reconciliation_admin_delivery_route_path(@route, params.permit(:date, :driver_id, :search, :visit_status, :return_to_tracking).to_h), alert: e.message
    end

    private

    def set_route
      @route = current_company.delivery_routes.includes(:driver).find(params[:id])
    end
  end
end
