class DailyPlanningController < ManagementController
  before_action -> { response.headers["Cache-Control"] = "no-store" }

  def show
    @date = requested_date
    @snapshot = OperationsSnapshot.new(company: Current.company, date: @date)
    @unassigned = @snapshot.orders.select { |order| order.pending? && order.visit_id.nil? }
    @drafts = @snapshot.runs.select(&:draft?)
    @destinations = (@snapshot.destination_runs.to_a + @drafts).uniq(&:id).select { |run| run.scheduled_date == @date }
  end

  def assign
    date = planning_date
    ids = Array(params[:order_ids]).reject(&:blank?).map(&:to_s).uniq
    raise ArgumentError, "Seleccioná al menos una entrega" if ids.empty?

    Current.company.with_lock do
      run = if params[:run_id].present?
        Current.company.delivery_runs.find(params[:run_id]).tap do |existing|
          raise ArgumentError, "La hoja cambió; actualizá el planificador" unless existing.draft? && existing.scheduled_date == date && existing.updated_at.iso8601(6) == params[:run_revision]
        end
      else
        cities = Current.company.delivery_orders.where(id: ids).joins(:customer).distinct.pluck("customers.city").sort
        zone = cities.one? ? cities.first : (cities.empty? ? "Sin zona" : "Varias zonas")
        Current.company.delivery_runs.new(name: "#{zone} · Sin repartidor · #{date.strftime('%d/%m/%Y')}", scheduled_date: date, status: :draft)
      end
      DeliveryRunPlanner.call(company: Current.company, delivery_run: run, order_ids: ids)
    end
    redirect_to daily_planning_path(date: date), notice: "Entregas agregadas al borrador. Revisá y publicá cada hoja cuando esté lista.", status: :see_other
  rescue ArgumentError, Date::Error, ActiveRecord::RecordInvalid, ActiveRecord::RecordNotFound => error
    redirect_to daily_planning_path(date: requested_date), alert: error.message, status: :see_other
  end

  def transfer
    date = planning_date
    rows = params.fetch(:orders, ActionController::Parameters.new)
    raise ArgumentError, "Selección de entregas inválida" unless rows.is_a?(ActionController::Parameters)
    items = rows.each_pair.filter_map do |id, row|
      next unless row.is_a?(ActionController::Parameters) && row[:selected] == "1"
      { id: id, revision: row[:revision] }
    end
    OperationsBulkDispatch.call(user: Current.user, items: items, target_run_id: params[:target_run_id],
      target_revision: params[:target_revision], date: date.iso8601, reason: params[:reason])
    redirect_to daily_planning_path(date: date), notice: "Entregas transferidas. La PWA mostrará el cambio al sincronizar.", status: :see_other
  rescue ArgumentError, Date::Error, ActiveRecord::RecordInvalid, ActiveRecord::RecordNotFound => error
    redirect_to daily_planning_path(date: requested_date), alert: error.message, status: :see_other
  end

  def reorder
    Current.company.with_lock do
      run = draft_run
      DeliveryRunReorderer.call(company: Current.company, delivery_run: run, visit_ids: params[:visit_ids])
      run.touch
    end
    render json: { ok: true }
  rescue ArgumentError, ActiveRecord::RecordInvalid => error
    render json: { error: error.message }, status: :conflict
  end

  def remove
    Current.company.with_lock do
      run = draft_run
      DeliveryRunPlanner.remove(company: Current.company, delivery_run: run, order_id: params[:order_id])
      run.touch
    end
    render json: { ok: true }
  rescue ArgumentError, ActiveRecord::RecordInvalid => error
    render json: { error: error.message }, status: :conflict
  end

  private

  def draft_run
    run = Current.company.delivery_runs.find(params[:run_id])
    raise ArgumentError, "La hoja cambió; actualizá el planificador" unless run.draft? && run.updated_at.iso8601(6) == params[:run_revision]
    run
  end

  def planning_date
    date = Date.iso8601(params[:date].to_s)
    raise ArgumentError, "Solo podés planificar hoy o una fecha posterior" if date < Current.company.local_date
    date
  end

  def requested_date
    return Current.company.local_date if params[:date].blank?
    Date.iso8601(params[:date].to_s)
  rescue Date::Error
    Current.company.local_date
  end
end
