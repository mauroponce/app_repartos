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
    redirect_to operations_path, notice: "Entrega actualizada. El repartidor recibirá el cambio al conectarse.", status: :see_other
  rescue ArgumentError, ActiveRecord::RecordInvalid => error
    redirect_to operations_path, alert: error.message, status: :see_other
  end

  def change_driver
    attributes = params.expect(driver_change: [ :driver_id, :assignment_version, :reason ])
    OperationsDriverAssignment.call(user: Current.user, run_id: params[:run_id], **attributes.to_h.symbolize_keys)
    redirect_to operations_path, notice: "Repartidor actualizado. La PWA mostrará el cambio al sincronizar; los intentos previos siguen intactos.", status: :see_other
  rescue ArgumentError, ActiveRecord::RecordInvalid => error
    redirect_to operations_path, alert: error.message, status: :see_other
  end

  private

  def requested_date
    return Current.company.local_date if params[:date].blank?
    Date.iso8601(params[:date].to_s)
  rescue Date::Error
    Current.company.local_date
  end
end
