class DailyPlanningController < ManagementController
  before_action -> { response.headers["Cache-Control"] = "no-store" }

  def show
    @date = requested_date
    @preparing = pending_recurrences?(@date)
    RecurringPreparationRequest.enqueue(company: Current.company, date: @date) if @preparing
    @snapshot = OperationsSnapshot.new(company: Current.company, date: @date)
    @unassigned = @snapshot.orders.select { |order| order.pending? && order.visit_id.nil? }
    @drafts = @snapshot.runs.select(&:draft?)
    @destinations = (@snapshot.destination_runs.to_a + @drafts).uniq(&:id).select { |run| run.scheduled_date == @date }
  end

  def status
    @date = requested_date
    @preparing = pending_recurrences?(@date)
    @snapshot = OperationsSnapshot.new(company: Current.company, date: @date)
    @unassigned = @snapshot.orders.select { |order| order.pending? && order.visit_id.nil? }
    versions = @snapshot.runs.map do |run|
      [ run.id, run.updated_at, run.status, run.manual_route_calculation&.updated_at,
        run.route_optimization_proposals.map { |proposal| [ proposal.id, proposal.updated_at, proposal.status ] },
        run.visits.map { |visit| [ visit.id, visit.updated_at, visit.status, visit.delivery_orders.map { |order| [ order.id, order.updated_at ] } ] } ]
    end
    etag = %("#{Digest::SHA256.hexdigest([ @date, Current.company.updated_at, RouteOptimization::Dataset.identity, versions,
      @snapshot.orders.map { |order| [ order.id, order.updated_at, order.status, order.visit_id ] }, @preparing ].to_json)}")
    response.headers["ETag"] = etag
    if request.headers["If-None-Match"] == etag
      head :not_modified
    else
      render turbo_stream: [ turbo_stream.replace("daily-planning-runs-list", partial: "daily_planning/runs_list"),
        turbo_stream.replace("daily-planning-orders-list", partial: "daily_planning/orders_list"),
        turbo_stream.replace("daily-planning-summary", partial: "daily_planning/summary") ]
    end
  end

  def prepare
    date = planning_date
    queued = RecurringPreparationRequest.enqueue(company: Current.company, date: date)
    respond_to do |format|
      format.json { render json: { ok: true, queued: queued } }
      format.html { redirect_to daily_planning_path(date: date), notice: queued ? "Preparación de recurrentes solicitada." : "La preparación de esta fecha ya está en curso o se completó recientemente.", status: :see_other }
    end
  rescue ArgumentError, Date::Error => error
    redirect_to daily_planning_path(date: requested_date), alert: error.message, status: :see_other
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

  def update_run
    run = nil
    Current.company.with_lock do
      run = draft_run
      attributes = params.expect(delivery_run: [ :name, :driver_id, :planning_departure ])
      raise ArgumentError, "El nombre no puede quedar vacío" if attributes[:name].to_s.strip.blank?
      run.name = attributes[:name].to_s.strip
      run.driver = attributes[:driver_id].present? ? Current.company.users.active.driver.find(attributes[:driver_id]) : nil
      run.planning_departure = attributes[:planning_departure].presence
      run.save!
    end
    redirect_to daily_planning_path(date: run.scheduled_date, run_id: run.id), notice: "Borrador actualizado. Revisá las estimaciones antes de publicar.", status: :see_other
  rescue ArgumentError, ActiveRecord::RecordInvalid, ActiveRecord::RecordNotFound => error
    redirect_to daily_planning_path(date: requested_date), alert: error.message, status: :see_other
  end

  def calculate
    run = draft_run
    ManualRouteCalculation.request!(user: Current.user, run: run)
    redirect_to daily_planning_path(date: run.scheduled_date, run_id: run.id), notice: "Cálculo vial solicitado. El resultado se actualizará automáticamente; la hoja sigue en borrador.", status: :see_other
  rescue ArgumentError, Osrm::Client::Error, ActiveRecord::RecordInvalid, ActiveRecord::RecordNotFound => error
    redirect_to daily_planning_path(date: requested_date), alert: error.message, status: :see_other
  end

  def optimize
    run = draft_run
    RouteOptimizationProposal.request!(user: Current.user, run: run)
    redirect_to daily_planning_path(date: run.scheduled_date, run_id: run.id), notice: "Propuesta solicitada. El resultado se actualizará automáticamente para revisar; la hoja sigue en borrador.", status: :see_other
  rescue ArgumentError, Osrm::Client::Error, ActiveRecord::RecordInvalid, ActiveRecord::RecordNotFound => error
    redirect_to daily_planning_path(date: requested_date), alert: error.message, status: :see_other
  end

  def publish
    run = Current.company.delivery_runs.find(params[:run_id])
    raise ArgumentError, "La hoja cambió; revisá la versión actual" unless run.updated_at.iso8601(6) == params[:run_revision]
    if params[:proposal_id].present?
      proposal = run.route_optimization_proposals.find(params[:proposal_id])
      raise ArgumentError, "La propuesta cambió; revisala de nuevo" unless proposal.fingerprint == params[:proposal_fingerprint]
      proposal.publish!(user: Current.user)
    else
      RoutePublication.use_manual!(user: Current.user, run: run, review_key: params[:review_key])
    end
    redirect_to daily_planning_path(date: run.scheduled_date, run_id: run.id), notice: "Hoja publicada. El repartidor la recibirá al sincronizar la PWA.", status: :see_other
  rescue ArgumentError, Osrm::Client::Error, ActiveRecord::RecordInvalid, ActiveRecord::RecordNotFound => error
    redirect_to daily_planning_path(date: requested_date), alert: error.message, status: :see_other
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

  def pending_recurrences?(date)
    return false if date < Current.company.local_date
    schedules = Current.company.delivery_schedules.applicable_on(date)
    orders = Current.company.delivery_orders.where(scheduled_date: date).where.not(delivery_schedule_id: nil).select(:delivery_schedule_id)
    omissions = Current.company.delivery_schedule_exceptions.where(scheduled_date: date).select(:delivery_schedule_id)
    historical = Current.company.visits.joins(:delivery_run).where(delivery_runs: { scheduled_date: date }).where.not(delivery_schedule_id: nil).select(:delivery_schedule_id)
    schedules.where.not(id: orders).where.not(id: omissions).where.not(id: historical).exists?
  end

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
