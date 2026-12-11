class OperationsController < ManagementController
  before_action -> { response.headers["Cache-Control"] = "no-store" }

  def show
    @snapshot = OperationsSnapshot.new(company: Current.company, date: requested_date)
  end

  def snapshot
    @snapshot = OperationsSnapshot.new(company: Current.company, date: requested_date)
    render turbo_stream: [
      turbo_stream.replace("operations-stats", partial: "operations/stats", locals: { snapshot: @snapshot }),
      turbo_stream.replace("operations-board", partial: "operations/board", locals: { snapshot: @snapshot })
    ]
  end

  def map_data
    snapshot = OperationsSnapshot.new(company: Current.company, date: requested_date)
    data = OperationsMapData.new(snapshot: snapshot).as_json
    etag = %("#{Digest::SHA256.hexdigest(data.except(:generated_at).to_json)}")
    response.headers["ETag"] = etag
    if request.headers["If-None-Match"] == etag
      head :not_modified
    else
      render json: data
    end
  end

  def change_assignment
    attributes = params.expect(dispatch: [ :target_run_id, :date, :revision, :reason ])
    OperationsDispatch.call(user: Current.user, order_id: params[:order_id], **attributes.to_h.symbolize_keys)
    respond_to do |format|
      format.json { render json: { ok: true } }
      format.html { redirect_to operations_path(date: params[:view_date].presence), notice: "Entrega actualizada. El repartidor recibirá el cambio al conectarse.", status: :see_other }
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
    redirect_to operations_path(date: params[:date]), notice: "#{moved.size} entregas reprogramadas. Los intentos confirmados conservan su historial.", status: :see_other
  rescue ArgumentError, Date::Error, ActiveRecord::RecordInvalid, ActiveRecord::RecordNotFound => error
    redirect_to operations_path(date: params[:date]), alert: error.message, status: :see_other
  end

  private

  def requested_date
    return Current.company.local_date if params[:date].blank?
    Date.iso8601(params[:date].to_s)
  rescue Date::Error
    Current.company.local_date
  end
end
