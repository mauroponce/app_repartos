class DailyPlanningController < ManagementController
  layout "admin_v2", only: :show
  before_action -> { response.headers["Cache-Control"] = "no-store" }

  def show
    @v2_page = :plan
    @date = requested_date
    WeeklyRouteGenerator.call(company: Current.company, date: @date) if @date >= Current.company.local_date
    @quick_customer = Current.company.customers.active.find_by(id: params[:quick_customer_id]) if params[:quick_customer_id].present?
    @quick_kind = params[:quick_kind] == "visit" ? "visit" : "delivery"
    @customer = @quick_customer
    @order_date = @date
    @order_day = @quick_customer ? QuickStopDay.call(company: Current.company, customer: @quick_customer, date: @date) : { state: "new", operation_kind: @quick_kind, items: [] }
    @products = Current.company.products.active.alphabetical.to_a
    session[date_session_key] = @date.iso8601
    load_date_counts
    @preparing = pending_recurrences?(@date)
    RecurringPreparationRequest.enqueue(company: Current.company, date: @date) if @preparing
    @snapshot = OperationsSnapshot.new(company: Current.company, date: @date)
    @driver_options = Current.company.users.active.driver.includes(:driver_work_periods).order(:name).to_a
    load_driver_work
    @vehicle_options = Current.company.vehicles.active.order(:name).to_a
    @unassigned = @snapshot.orders.select { |order| order.pending? && order.visit_id.nil? }
    if params[:sample] == "kangoo" && Current.user.email_address == DemoV2Seeds::ADMIN_EMAIL && @date == DemoV2Seeds::DATE &&
        @snapshot.runs.empty? && @unassigned.size == 12 && @unassigned.sum { |order| order.package_count.to_i } == 120
      @selected_driver = @driver_options.find { |driver| driver.name == "Camila Acosta" }
      @driver_work = DriverRouteWork.new(snapshot: @snapshot, driver: @selected_driver) if @selected_driver
      @sample_order_ids = @unassigned.map { |order| order.id.to_s } if @selected_driver
    end
    load_starter_customers
    @drafts = @snapshot.planning_runs
    @destinations = @snapshot.runs.select { |run| run.draft? || (run.status.in?(%w[assigned in_progress]) && run.driver&.active?) }
    @status_etag = planner_etag
    @workspace = workspace_data
  end

  def status
    @date = requested_date
    WeeklyRouteGenerator.call(company: Current.company, date: @date) if @date >= Current.company.local_date
    load_date_counts
    @preparing = pending_recurrences?(@date)
    @snapshot = OperationsSnapshot.new(company: Current.company, date: @date)
    @driver_options = Current.company.users.active.driver.includes(:driver_work_periods).order(:name).to_a
    load_driver_work
    @vehicle_options = Current.company.vehicles.active.order(:name).to_a
    @unassigned = @snapshot.orders.select { |order| order.pending? && order.visit_id.nil? }
    load_starter_customers
    @drafts = @snapshot.planning_runs
    @destinations = @snapshot.runs.select { |run| run.draft? || (run.status.in?(%w[assigned in_progress]) && run.driver&.active?) }
    etag = planner_etag
    response.headers["ETag"] = etag
    if request.headers["If-None-Match"] == etag
      head :not_modified
    else
      render json: workspace_data
    end
  end

  def save_preparation
    run = PlanningPreparation.call(user: Current.user, date: planning_date, run_id: params[:run_id], revision: params[:run_revision],
      generation_key: params[:generation_key], order_ids: params[:order_ids],
      attributes: params.expect(delivery_run: [ :name, :driver_id, :vehicle_id, :planning_departure, :routing_origin, :routing_return_to_depot ]),
      repeat_weekly: params[:repeat_weekly], change_scope: params[:change_scope])
    render json: { ok: true, run_id: run.id.to_s, revision: run.updated_at.iso8601(6), message: "Borrador guardado. Todavía no está publicado." }
  rescue ArgumentError, Date::Error, ActiveRecord::RecordInvalid, ActiveRecord::RecordNotFound => error
    respond_action_error(error)
  end

  def split_preparation
    rows = params[:segments]
    raise ArgumentError, "La división es inválida" unless rows.is_a?(Array)
    segments = rows.map { |row| row.permit(:generation_key, :departure, order_ids: []).to_h }
    runs = PlanningSplit.call(user: Current.user, date: planning_date, segments: segments,
      attributes: params.expect(delivery_run: [ :driver_id, :vehicle_id ]), repeat_weekly: params[:repeat_weekly])
    render json: { ok: true, run_ids: runs.map { |run| run.id.to_s }, message: "Vueltas guardadas como borradores. Todavía no están publicadas." }
  rescue ArgumentError, Date::Error, ActiveRecord::RecordInvalid, ActiveRecord::RecordNotFound => error
    respond_action_error(error)
  end

  def update_packages
    order = PlanningPackageQuantity.call(user: Current.user, order_id: params[:order_id],
      revision: params[:order_revision], package_count: params[:package_count])
    render json: { ok: true, order_id: order.id.to_s, revision: order.updated_at.iso8601(6),
      run_revision: order.visit&.delivery_run&.updated_at&.iso8601(6),
      message: "Cantidad actualizada solo para el #{I18n.l(order.scheduled_date, format: "%a %-d %b")}." }
  rescue ArgumentError, TypeError, ActiveRecord::RecordInvalid, ActiveRecord::RecordNotFound => error
    respond_action_error(error)
  end

  def locate
    Current.company.with_lock do
      customer = Current.company.customers.active.find(params[:customer_id])
      raise ArgumentError, "El cliente cambió; actualizá antes de confirmar el punto" unless customer.updated_at.iso8601(6) == params[:customer_revision]
      latitude, longitude = Float(params[:latitude]), Float(params[:longitude])
      unless latitude.finite? && longitude.finite? && Geocoding::ProvinceBoundary.contains?(Current.company.province, latitude, longitude)
        raise ArgumentError, "El punto debe estar dentro de #{Current.company.province}"
      end
      customer.assign_attributes(latitude: latitude, longitude: longitude, location_confirmed: true)
      customer.save!(context: :geocoded)
    end
    render json: { ok: true, message: "Punto confirmado. Se conservó la dirección histórica de cada pedido." }
  rescue ArgumentError, TypeError, ActiveRecord::RecordInvalid, ActiveRecord::RecordNotFound => error
    render json: { error: error.message }, status: :conflict
  end

  def selection_status
    date = Date.iso8601(params[:date].to_s)
    ids = Array(params[:ids]).map(&:to_s).uniq
    raise ArgumentError, "Selección inválida" if ids.size > 100 || !ids.all? { |id| id.match?(/\A\d+\z/) }
    orders = Current.company.delivery_orders.includes(visit: :delivery_run).where(id: ids).index_by { |order| order.id.to_s }
    render json: ids.map { |id|
      order = orders[id]
      reason = if order.nil?
        "Ya no está disponible en esta empresa"
      elsif order.cancelled?
        "Fue cancelado"
      elsif !order.pending?
        "Ya tiene un resultado confirmado"
      elsif order.scheduled_date != date
        "Ahora corresponde al #{I18n.l(order.scheduled_date)}"
      elsif order.visit_id
        "Ya está en la vuelta #{order.visit.delivery_run.name}"
      else
        "Revisá la selección actual"
      end
      { id: id, name: order&.customer_name, reason: reason }
    }
  rescue ArgumentError, Date::Error
    render json: { error: "Selección inválida" }, status: :unprocessable_entity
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

    run = nil
    Current.company.with_lock do
      run = if params[:run_id].present?
        Current.company.delivery_runs.find(params[:run_id]).tap do |existing|
          raise ArgumentError, "La hoja cambió; actualizá el planificador" unless existing.draft? && existing.scheduled_date == date && existing.updated_at.iso8601(6) == params[:run_revision]
          cancel_pending_publication(existing)
        end
      else
        cities = Current.company.delivery_orders.where(id: ids).joins(:customer).distinct.pluck("customers.city").sort
        zone = cities.one? ? cities.first : (cities.empty? ? "Sin zona" : "Varias zonas")
        Current.company.delivery_runs.new(name: "#{zone} · Sin repartidor · #{date.strftime('%d/%m/%Y')}", scheduled_date: date, status: :draft)
      end
      DeliveryRunPlanner.call(company: Current.company, delivery_run: run, order_ids: ids)
    end
    redirect_to daily_planning_path(date: date, run_id: run.id), notice: "Entregas agregadas al borrador. Revisá y publicá cada hoja cuando esté lista.", status: :see_other
  rescue ArgumentError, Date::Error, ActiveRecord::RecordInvalid, ActiveRecord::RecordNotFound => error
    redirect_to daily_planning_path(date: requested_date), alert: error.message, status: :see_other
  end

  def optimize_driver
    date = planning_date
    driver = Current.company.users.active.driver.find(params[:driver_id])
    ids = Array(params[:order_ids]).reject(&:blank?).map(&:to_s).uniq
    run = nil
    prepared = false
    prepared_revision = nil
    Current.company.with_lock do
      run = if params[:run_id].present?
        Current.company.delivery_runs.find(params[:run_id]).tap do |existing|
          raise ArgumentError, "Elegí un borrador de este repartidor y fecha" unless existing.draft? && existing.driver_id == driver.id && existing.scheduled_date == date
          raise ArgumentError, "La hoja cambió; actualizá el planificador" unless existing.updated_at.iso8601(6) == params[:run_revision]
        end
      else
        key = params[:generation_key].to_s
        raise ArgumentError, "Actualizá el planificador antes de crear la vuelta" unless key.match?(/\A[0-9a-f-]{36}\z/i)
        Current.company.delivery_runs.find_by(generation_key: key) || Current.company.delivery_runs.new(
          name: "Ruta de #{driver.name} · #{date.strftime('%d/%m/%Y')}", scheduled_date: date,
          driver: driver, status: :draft, generation_key: key)
      end
      raise ArgumentError, "La vuelta cambió; actualizá el planificador" unless run.scheduled_date == date && run.driver_id == driver.id && run.draft?
      orders = Current.company.delivery_orders.where(id: ids).includes(:visit).index_by { |order| order.id.to_s }
      unavailable = ids.find { |id|
        order = orders[id]
        order.nil? || !order.pending? || order.scheduled_date != date || (order.visit_id && order.visit&.delivery_run_id != run.id)
      }
      if unavailable
        order = orders[unavailable]
        reason = if order.nil?
          "ya no está disponible en esta empresa"
        elsif !order.pending?
          "ya tiene un resultado o fue cancelado"
        elsif order.scheduled_date != date
          "corresponde a otra fecha"
        else
          "ya pertenece a otra vuelta"
        end
        raise ArgumentError, "El pedido ##{unavailable} #{reason}. Actualizá la selección."
      end
      raise ArgumentError, "Elegí al menos una entrega o visita" if run.new_record? && ids.empty?
      new_orders = orders.values.select { |order| order.visit_id.nil? }
      count = DriverRouteWork.new(snapshot: OperationsSnapshot.new(company: Current.company, date: date), driver: driver).stop_count(run: run.persisted? ? run : nil, orders: new_orders)
      raise ArgumentError, "La vuelta no tiene paradas; seleccioná al menos una entrega o visita" if count.zero?
      raise ArgumentError, "Son #{count} paradas; separá la selección en vueltas de hasta 100" if count > RouteOptimization::Problem::MAX_STOPS
      run.save! if run.new_record?
      DeliveryRunPlanner.call(company: Current.company, delivery_run: run, order_ids: ids) if ids.any?
      settings = params.fetch(:optimization, ActionController::Parameters.new).permit(:departure, :origin, :return_to_depot)
      if settings.present?
        run.planning_departure = settings[:departure].presence
        run.routing_origin = settings[:origin] == "open" ? "open" : "company"
        run.routing_return_to_depot = run.routing_origin == "open" ? false : ActiveModel::Type::Boolean.new.cast(settings[:return_to_depot])
        run.save!
      end
      cancel_pending_publication(run)
      prepared_revision = run.updated_at.iso8601(6)
    end
    prepared = true
    if run.reload.visits.count == 1
      if run.routing_origin == "open"
        return respond_action(run, "Borrador guardado sin calcular. Con inicio en el primer cliente no hay tramo vial de aproximación; revisá el orden y publicá sólo cuando lo confirmes.", by_driver: true)
      end
      ManualRouteCalculation.request!(user: Current.user, run: run, expected_revision: prepared_revision)
      return respond_action(run, "Cálculo del único tramo solicitado. El borrador sigue sin publicar.", by_driver: true)
    end
    proposal = RouteOptimizationProposal.request!(user: Current.user, run: run, expected_revision: prepared_revision, expected_driver_id: driver.id)
    respond_action(run, "Propuesta ##{proposal.id} solicitada. El borrador se guardó y sigue sin publicar.", proposal: proposal, by_driver: true)
  rescue ArgumentError, Date::Error, Osrm::Client::Error, ActiveRecord::RecordInvalid, ActiveRecord::RecordNotFound => error
    if prepared
      respond_action_error(ArgumentError.new("Borrador guardado; no se pudo calcular el recorrido: #{error.message}. Revisá y reintentá en la misma vuelta."), run: run)
    else
      respond_action_error(error)
    end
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
      cancel_pending_publication(run)
      DeliveryRunReorderer.call(company: Current.company, delivery_run: run, visit_ids: params[:visit_ids])
    end
    render json: { ok: true }
  rescue ArgumentError, ActiveRecord::RecordInvalid => error
    render json: { error: error.message }, status: :conflict
  end

  def update_run
    run = nil
    Current.company.with_lock do
      run = draft_run
      attributes = params.expect(delivery_run: [ :name, :driver_id, :vehicle_id, :planning_departure, :routing_origin, :routing_return_to_depot ])
      raise ArgumentError, "El nombre no puede quedar vacío" if attributes[:name].to_s.strip.blank?
      cancel_pending_publication(run)
      run.name = attributes[:name].to_s.strip
      run.driver = if attributes[:driver_id].present?
        attributes[:driver_id].to_i == run.driver_id ? run.driver : Current.company.users.active.driver.find(attributes[:driver_id])
      end
      run.vehicle = if attributes[:vehicle_id].present?
        attributes[:vehicle_id].to_i == run.vehicle_id ? run.vehicle : Current.company.vehicles.active.find(attributes[:vehicle_id])
      end
      run.planning_departure = attributes[:planning_departure].presence
      if attributes.key?(:routing_origin)
        raise ArgumentError, "Elegí depósito o primer cliente" unless attributes[:routing_origin].in?(%w[company open])
        run.routing_origin = attributes[:routing_origin]
      end
      if attributes.key?(:routing_return_to_depot)
        run.routing_return_to_depot = run.routing_origin == "open" ? false : ActiveModel::Type::Boolean.new.cast(attributes[:routing_return_to_depot])
      end
      run.save!
    end
    respond_action(run, "Borrador actualizado. Revisá las estimaciones antes de publicar.")
  rescue ArgumentError, ActiveRecord::RecordInvalid, ActiveRecord::RecordNotFound => error
    respond_action_error(error)
  end

  def calculate
    run = draft_run
    ManualRouteCalculation.request!(user: Current.user, run: run, expected_revision: params[:run_revision])
    respond_action(run, "Cálculo vial solicitado. La hoja sigue en borrador.")
  rescue ArgumentError, Osrm::Client::Error, ActiveRecord::RecordInvalid, ActiveRecord::RecordNotFound => error
    respond_action_error(error)
  end

  def optimize
    run = draft_run
    proposal = RouteOptimizationProposal.request!(user: Current.user, run: run, expected_revision: params[:run_revision])
    respond_action(run, "Propuesta ##{proposal.id} solicitada para revisar. La hoja sigue en borrador.", proposal: proposal)
  rescue ArgumentError, Osrm::Client::Error, ActiveRecord::RecordInvalid, ActiveRecord::RecordNotFound => error
    respond_action_error(error)
  end

  def publish
    run = Current.company.delivery_runs.find(params[:run_id])
    raise ArgumentError, "La hoja cambió; revisá la versión actual" unless run.updated_at.iso8601(6) == params[:run_revision]
    if params[:proposal_id].present?
      proposal = run.route_optimization_proposals.find(params[:proposal_id])
      raise ArgumentError, "La propuesta cambió; revisala de nuevo" unless proposal.fingerprint == params[:proposal_fingerprint]
      raise ArgumentError, "Revisá la hoja antes de publicar" if params[:review_key].blank?
      raise ArgumentError, "Revisá el orden propuesto antes de publicar" if Array(params[:visit_ids]).empty?
      proposal.publish!(user: Current.user, review_key: params[:review_key], expected_revision: params[:run_revision],
        expected_fingerprint: params[:proposal_fingerprint], expected_visit_ids: params[:visit_ids])
    else
      raise ArgumentError, "Revisá la hoja antes de publicar" if params[:review_key].blank?
      RoutePublication.use_manual!(user: Current.user, run: run, review_key: params[:review_key], expected_revision: params[:run_revision])
    end
    respond_action(run, "Hoja publicada. El repartidor la recibirá al sincronizar la PWA.")
  rescue ArgumentError, Osrm::Client::Error, ActiveRecord::RecordInvalid, ActiveRecord::RecordNotFound => error
    respond_action_error(error)
  end

  def remove
    Current.company.with_lock do
      run = draft_run
      cancel_pending_publication(run)
      DeliveryRunPlanner.remove(company: Current.company, delivery_run: run, order_id: params[:order_id])
    end
    render json: { ok: true }
  rescue ArgumentError, ActiveRecord::RecordInvalid => error
    render json: { error: error.message }, status: :conflict
  end

  def remove_weekly_draft
    run = Current.company.delivery_runs.find(params[:run_id])
    raise ArgumentError, "La vuelta cambió; actualizá antes de quitarla" unless run.updated_at.iso8601(6) == params[:run_revision]
    WeeklyRouteManagement.remove_draft!(company: Current.company, run: run, expected_revision: params[:run_revision], expected_template_revision: params[:template_revision])
    render json: { ok: true, message: "Borrador quitado. Sus entregas vuelven a estar disponibles en esta fecha." }
  rescue ArgumentError, ActiveRecord::RecordInvalid, ActiveRecord::RecordNotFound => error
    respond_action_error(error, run: run)
  end

  def stop_weekly_route
    run = Current.company.delivery_runs.find(params[:run_id])
    raise ArgumentError, "La vuelta cambió; actualizá antes de cambiar la repetición" unless run.updated_at.iso8601(6) == params[:run_revision]
    from = Date.iso8601(params[:from].to_s)
    WeeklyRouteManagement.stop!(company: Current.company, run: run, from: from, expected_revision: params[:run_revision], expected_template_revision: params[:template_revision])
    render json: { ok: true, message: "La ruta dejará de repetirse desde #{I18n.l(from)}. Las hojas anteriores conservan su historial." }
  rescue ArgumentError, Date::Error, ActiveRecord::RecordInvalid, ActiveRecord::RecordNotFound => error
    respond_action_error(error, run: run)
  end

  def omit_weekly_occurrence
    date = planning_date
    result = WeeklyOccurrenceOmission.omit!(company: Current.company, order_id: params[:order_id], date: date,
      expected_order_revision: params[:order_revision], expected_visit_id: params[:visit_id],
      expected_run_id: params[:run_id], expected_run_revision: params[:run_revision], expected_review_key: params[:review_key])
    render json: { ok: true, run_revision: result[:run_revision], empty: result[:empty],
      message: "Obligación omitida solo el #{I18n.l(date)}. #{result[:empty] ? 'El borrador quedó sin paradas y se cerró. ' : ''}Podés recuperarla en Rutas del día." }
  rescue ArgumentError, ActiveRecord::RecordInvalid, ActiveRecord::RecordNotFound => error
    respond_action_error(error)
  end

  def recover_weekly_occurrence
    date = planning_date
    WeeklyOccurrenceOmission.recover!(company: Current.company, schedule_id: params[:schedule_id], date: date)
    render json: { ok: true, message: "Obligación recuperada. Ya está disponible para esta fecha." }
  rescue ArgumentError, ActiveRecord::RecordInvalid, ActiveRecord::RecordNotFound => error
    respond_action_error(error)
  end

  private

  def workspace_data
    PlanningWorkspace.new(snapshot: @snapshot, drivers: @driver_options, vehicles: @vehicle_options, preparing: @preparing).as_json.merge(
      dateCounts: @date_counts, starterCustomerIds: @starter_customers&.map(&:id))
  end

  def load_starter_customers
    return unless @unassigned.empty? && @snapshot.planning_runs.empty? && @snapshot.published_runs.empty? && !@preparing

    @starter_customers = Current.company.customers.active.order(:name, :id).limit(8).to_a
    @has_customers = @starter_customers.any?
  end

  def load_date_counts
    @quick_dates = (0..7).map { |offset| Current.company.local_date + offset }
    dates = (@quick_dates + [ @date ]).uniq
    orders = Current.company.delivery_orders.where(scheduled_date: dates).where.not(status: :cancelled)
    runs = Current.company.delivery_runs.where(scheduled_date: dates).where.not(status: :cancelled)
    blocked_ids = RoutePublication.where(company: Current.company, state: %w[pending failed]).select(:delivery_run_id)
    @date_counts = { orders: orders.group(:scheduled_date).count,
      customers: orders.group(:scheduled_date).distinct.count(:customer_id),
      unassigned: orders.pending.where(visit_id: nil).group(:scheduled_date).count,
      drafts: runs.where(id: blocked_ids).or(runs.draft).group(:scheduled_date).count,
      published: runs.where(status: %w[assigned in_progress completed]).where.not(id: blocked_ids).group(:scheduled_date).count }
    @date_counts_key = Digest::SHA256.hexdigest([ @quick_dates, @date_counts ].to_json)
  end

  def planner_etag
    versions = @snapshot.runs.map do |run|
      [ run.id, run.updated_at, run.status, run.route_publication&.state, run.route_publication&.updated_at,
        run.driver&.updated_at, run.vehicle&.updated_at, run.manual_route_calculation&.updated_at,
        run.route_optimization_proposals.map { |proposal| [ proposal.id, proposal.updated_at, proposal.status, proposal.expires_at <= Time.current ] },
        run.visits.map { |visit| [ visit.id, visit.updated_at, visit.status, visit.delivery_orders.map { |order| [ order.id, order.updated_at ] } ] } ]
    end
    %("#{Digest::SHA256.hexdigest([ @date, @date_counts_key, Current.company.updated_at, RouteOptimization::Dataset.identity, versions,
      @driver_options.map { |driver| [ driver.id, driver.updated_at ] }, @vehicle_options.map { |vehicle| [ vehicle.id, vehicle.updated_at ] },
      @snapshot.orders.map { |order| [ order.id, order.updated_at, order.status, order.visit_id, order.customer.updated_at,
        order.driver_profile&.updated_at, order.driver_profile&.user_id ] },
      @starter_customers&.map { |customer| [ customer.id, customer.updated_at ] }, @has_customers, @preparing ].to_json)}")
  end

  def cancel_pending_publication(run)
    publication = run.route_publication
    publication.use_manual! if publication&.blocked? || publication&.state == "ready"
  end

  def respond_action(run, message, proposal: nil, by_driver: false)
    respond_to do |format|
      format.json { render json: { ok: true, message: message, run_id: run.id,
        proposal_id: proposal&.id, proposal_expires_at: proposal&.expires_at&.iso8601,
        follow_up_url: (operations_path(date: run.scheduled_date, run_id: run.id) if run.reload.published_for_follow_up?) } }
      format.html { redirect_to daily_planning_path(date: run.scheduled_date, run_id: run.id, driver_id: (run.driver_id if by_driver)), notice: message, status: :see_other }
    end
  end

  def respond_action_error(error, run: nil)
    respond_to do |format|
      format.json { render json: { error: error.message, run_id: run&.id }, status: :conflict }
      format.html { redirect_to(run ? daily_planning_path(date: run.scheduled_date, run_id: run.id, driver_id: run.driver_id) : daily_planning_path(date: requested_date), alert: error.message, status: :see_other) }
    end
  end

  def pending_recurrences?(date)
    return false if date < Current.company.local_date
    schedules = Current.company.delivery_schedules.applicable_on(date)
    orders = Current.company.delivery_orders.where(scheduled_date: date).where.not(delivery_schedule_id: nil).select(:delivery_schedule_id)
    omissions = Current.company.delivery_schedule_exceptions.where(scheduled_date: date).select(:delivery_schedule_id)
    historical = Current.company.visits.joins(:delivery_run).where(delivery_runs: { scheduled_date: date }).where.not(delivery_schedule_id: nil).select(:delivery_schedule_id)
    schedules.where.not(id: orders).where.not(id: omissions).where.not(id: historical).exists?
  end

  def load_driver_work
    @selected_driver = @driver_options.find { |driver| driver.id.to_s == params[:driver_id].to_s }
    @driver_work = DriverRouteWork.new(snapshot: @snapshot, driver: @selected_driver) if @selected_driver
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
    if params[:date].present?
      return Date.iso8601(params[:date].to_s)
    end
    if params[:order_ids].present?
      preselected = Current.company.delivery_orders.where(id: Array(params[:order_ids])).minimum(:scheduled_date)
      return preselected if preselected
    end
    saved = session[date_session_key]
    return Date.iso8601(saved) if saved.present?
    today = Current.company.local_date
    has_orders = Current.company.delivery_orders.pending.where(scheduled_date: today, visit_id: nil).exists?
    has_runs = Current.company.delivery_runs.where(scheduled_date: today).where.not(status: :cancelled)
      .includes(:route_publication).any? { |run| !run.published_for_follow_up? }
    has_orders || has_runs || pending_recurrences?(today) ? today :
      (Current.company.delivery_orders.exists? || Current.company.delivery_runs.exists? ? today + 1 : today)
  rescue Date::Error
    Current.company.local_date
  end

  def date_session_key
    "planning_date:#{Current.company.id}:#{Current.user.id}"
  end
end
