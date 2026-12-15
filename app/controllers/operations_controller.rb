class OperationsController < ManagementController
  layout "admin_v2", only: %i[show bulk_transfer]
  before_action -> { response.headers["Cache-Control"] = "no-store" }

  def show
    @v2_page = :follow
    @date = requested_date
    session[date_session_key] = requested_date.iso8601
    load_show
    @reprogrammed_order = Current.company.delivery_orders.find_by(id: params[:reprogrammed_order_id]) if params[:reprogrammed_order_id].present?
  end

  def load_show
    @v2_page = :follow
    @date = requested_date
    @snapshot = OperationsSnapshot.new(company: Current.company, date: requested_date)
    @getting_started = {
      depot: Current.company.depot_latitude.present? && Current.company.depot_longitude.present?,
      driver: Current.company.users.active.driver.exists?,
      vehicle: Current.company.vehicles.active.exists?,
      customer: Current.company.customers.active.exists?,
      orders: Current.company.delivery_orders.exists?,
      runs: Current.company.delivery_runs.where.not(status: :cancelled).exists?
    }
    @show_start_guide = !@getting_started[:runs] && !(@getting_started[:orders] && @getting_started[:driver])
    @show_first_route = !@getting_started[:runs] && @getting_started[:orders]
    @first_route_date = Current.company.delivery_orders.pending.where("scheduled_date >= ?", Current.company.local_date).minimum(:scheduled_date) || Current.company.local_date if @show_first_route
  end

  def bulk_transfer
    rows = params.fetch(:orders, ActionController::Parameters.new)
    raise ArgumentError, "Selección de entregas inválida" unless rows.is_a?(ActionController::Parameters)
    items = rows.each_pair.filter_map do |id, row|
      { id: id, revision: row[:revision] } if row.is_a?(ActionController::Parameters) && row[:selected] == "1"
    end
    target = Current.company.delivery_runs.find(params[:target_run_id])
    OperationsBulkDispatch.call(user: Current.user, items: items, target_run_id: target.id,
      target_revision: params[:target_revision], date: target.scheduled_date.iso8601, reason: params[:reason])
    redirect_to operations_path(date: params[:date], run_id: target.id), notice: "Entregas transferidas. La PWA mostrará el cambio al sincronizar.", status: :see_other
  rescue ArgumentError, Date::Error, ActiveRecord::RecordInvalid, ActiveRecord::RecordNotFound => error
    @transfer_selection = Array(items).map { |item| item[:id].to_s }
    @transfer_error = error.message
    load_show
    render :show, status: :unprocessable_entity
  end

  def snapshot
    @snapshot = OperationsSnapshot.new(company: Current.company, date: requested_date)
    request_id = params[:request_id].to_s.match?(/\A\d+\z/) ? params[:request_id].to_s : nil
    render turbo_stream: [
      turbo_stream.replace("operations-stats", partial: "operations/stats", locals: { snapshot: @snapshot, request_id: request_id }),
      turbo_stream.replace("operations-board", partial: "operations/board", locals: { snapshot: @snapshot, request_id: request_id })
    ]
  end

  def map_data
    snapshot = OperationsSnapshot.new(company: Current.company, date: requested_date)
    data = OperationsMapData.new(snapshot: snapshot, screen: params[:screen] == "planning" ? :planning : :follow_up).as_json
    etag = %("#{Digest::SHA256.hexdigest(data.except(:generated_at).to_json)}")
    response.headers["ETag"] = etag
    if request.headers["If-None-Match"] == etag
      head :not_modified
    else
      render json: data
    end
  end

  def order_detail
    order = Current.company.delivery_orders.includes(delivery_order_items: :delivery_item).find(params[:order_id])
    render json: OperationsMapData.order_detail(order)
  end

  def change_assignment
    attributes = params.expect(dispatch: [ :target_run_id, :date, :revision, :reason ])
    order = OperationsDispatch.call(user: Current.user, order_id: params[:order_id], **attributes.to_h.symbolize_keys)
    destination_state = order.visit&.delivery_run&.status == "draft" ? "draft" : order.visit_id ? "published" : "unassigned"
    respond_to do |format|
      format.json { render json: { ok: true, order_id: order.id, destination_state: destination_state } }
      format.html { redirect_to operations_path(date: params[:view_date].presence), notice: destination_state == "published" ? "Entrega actualizada. El repartidor recibirá el cambio al conectarse." : "Entrega actualizada. Revisá la nueva fecha o publicá el borrador cuando corresponda.", status: :see_other }
    end
  rescue ArgumentError, ActiveRecord::RecordInvalid => error
    respond_to do |format|
      format.json { render json: { error: error.message }, status: :conflict }
      format.html { redirect_to operations_path(date: params[:view_date].presence), alert: error.message, status: :see_other }
    end
  end

  def change_driver
    attributes = params.expect(driver_change: [ :driver_id, :assignment_version, :reason ])
    OperationsDriverAssignment.call(user: Current.user, run_id: params[:run_id], **attributes.to_h.symbolize_keys)
    respond_to do |format|
      format.json { render json: { ok: true } }
      format.html { redirect_to operations_path(date: params[:view_date].presence), notice: "Repartidor actualizado. La PWA mostrará el cambio al sincronizar; los intentos previos siguen intactos.", status: :see_other }
    end
  rescue ArgumentError, ActiveRecord::RecordInvalid => error
    respond_to do |format|
      format.json { render json: { error: error.message }, status: :conflict }
      format.html { redirect_to operations_path(date: params[:view_date].presence), alert: error.message, status: :see_other }
    end
  end

  def change_vehicle
    attributes = params.expect(vehicle_change: %i[vehicle_id vehicle_version reason])
    run = OperationsVehicleAssignment.call(user: Current.user, run_id: params[:run_id], **attributes.to_h.symbolize_keys)
    respond_to do |format|
      format.json { render json: { ok: true, vehicle: run.vehicle&.label } }
      format.html { redirect_to operations_path(date: params[:view_date].presence || run.scheduled_date), notice: "Vehículo actualizado. La PWA mostrará el dato al sincronizar.", status: :see_other }
    end
  rescue ArgumentError, ActiveRecord::RecordInvalid => error
    respond_to do |format|
      format.json { render json: { error: error.message }, status: :conflict }
      format.html { redirect_to operations_path(date: params[:view_date].presence), alert: error.message, status: :see_other }
    end
  end

  def reschedule_closure
    rows = params.fetch(:orders, ActionController::Parameters.new)
    raise ArgumentError, "Selección inválida" unless rows.is_a?(ActionController::Parameters)
    items = rows.each_pair.filter_map do |id, row|
      { id: id, revision: row[:revision] } if row.is_a?(ActionController::Parameters) && row[:selected] == "1"
    end
    moved = OperationsClosureRescheduler.call(user: Current.user, items: items, date: params[:target_date], reason: params[:reason])
    redirect_to operations_path(date: params[:date], reprogrammed_order_id: (moved.first.id if moved.one?)), notice: "#{moved.size} entregas reprogramadas. Los intentos confirmados conservan su historial.", status: :see_other
  rescue ArgumentError, Date::Error, ActiveRecord::RecordInvalid, ActiveRecord::RecordNotFound => error
    redirect_to operations_path(date: params[:date]), alert: error.message, status: :see_other
  end

  private

  def requested_date
    Date.iso8601(params[:date].presence || session[date_session_key].presence || Current.company.local_date.iso8601)
  rescue Date::Error
    Current.company.local_date
  end

  def date_session_key
    "follow_up_date:#{Current.company.id}:#{Current.user.id}"
  end
end
