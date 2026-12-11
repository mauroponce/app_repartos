class DeliveryRunsController < ManagementController
  before_action :set_run, only: [ :show, :edit, :update, :add_orders, :remove_order, :reorder, :plan, :save_plan, :load_plan ]
  before_action :load_drivers, only: [ :create, :edit, :update, :index, :plan, :save_plan, :multi ]

  def index
    runs = Current.company.delivery_runs.includes(:driver, :route_publication, visits: [ :delivery_orders, :delivery_items ])
    runs = runs.where(scheduled_date: params[:date]) if params[:date].present?
    runs = runs.where(driver_id: params[:driver_id]) if params[:driver_id].present?
    runs = runs.where(status: params[:status]) if params[:status].present?
    @delivery_runs = paginate(runs.order(scheduled_date: :desc, id: :desc))
  end

  def new
    selected = Current.company.delivery_orders.unplanned.where(id: Array(params[:order_ids]))
    if selected.distinct.count(:scheduled_date) > 1
      return redirect_to delivery_orders_path, alert: "Seleccioná entregas de una misma fecha para crear una hoja de ruta."
    end
    date = selected.first&.scheduled_date || params[:date].presence || Current.company.local_date
    redirect_to daily_planning_path(date: date, order_ids: selected.pluck(:id)), status: :see_other
  end

  def multi
    selected = Current.company.delivery_orders.unplanned.where(id: Array(params[:order_ids]))
    if selected.distinct.count(:scheduled_date) > 1
      return redirect_to delivery_orders_path, alert: "Seleccioná entregas de una misma fecha para planificar varios repartidores."
    end
    date = params[:date].presence || selected.first&.scheduled_date || Current.company.local_date
    @delivery_run = Current.company.delivery_runs.new(scheduled_date: date, name: "")
    @selected_ids = selected.pluck(:id).map(&:to_s)
    load_available_orders
  end

  def create
    @delivery_run = Current.company.delivery_runs.new(run_params.except(:driver_id))
    @delivery_run.driver = selected_driver
    assign_routing_options
    automatic = params[:confirm_and_optimize] == "1"
    @delivery_run.status = :draft if params[:planning_action].present? || automatic || !@delivery_run.status.in?(%w[draft assigned])
    @selected_ids = selected_order_ids
    @delivery_run.name = generated_name if @delivery_run.name.blank?
    proposal = nil
    Current.company.with_lock do
      DeliveryRunPlanner.call(company: Current.company, delivery_run: @delivery_run, order_ids: @selected_ids)
      if params[:planning_action] == "optimize"
        proposal = RouteOptimizationProposal.request!(user: Current.user, run: @delivery_run, settings: optimization_settings)
      end
      RoutePublication.request!(user: Current.user, run: @delivery_run) if automatic
    end
    destination = proposal ? delivery_run_optimization_proposal_path(@delivery_run, proposal) : delivery_run_path(@delivery_run)
    message = if proposal
      "Propuesta solicitada. La hoja sigue en borrador hasta que confirmes la publicación."
    elsif automatic
      "Confirmación recibida. Preparando el recorrido en segundo plano antes de publicarlo."
    else
      "Hoja guardada."
    end
    redirect_to destination, notice: message, status: :see_other
  rescue Osrm::Client::Error, ActiveRecord::RecordInvalid, ArgumentError => error
    @delivery_run.errors.add(:base, error.message)
    load_available_orders
    render :plan, status: :unprocessable_entity
  end

  def plan
    raise ActiveRecord::RecordNotFound unless @delivery_run.editable?
    @selected_ids = @delivery_run.delivery_orders.pluck(:id).map(&:to_s)
    proposal = @delivery_run.route_optimization_proposals.where(status: "ready").order(id: :desc).first
    readiness = RouteOptimization::Readiness.new(run: @delivery_run, proposal: proposal)
    @workspace_estimate = proposal.result["original"] if readiness.current? && proposal.result.dig("original", "feasible")
    load_available_orders
    render :plan
  end

  def save_plan
    @selected_ids = selected_order_ids
    proposal = nil
    Current.company.with_lock do
      @delivery_run.reload
      raise ArgumentError, "La hoja ya no admite planificación" unless @delivery_run.editable?
      raise ArgumentError, "La fecha de una hoja existente no se puede cambiar" unless run_params[:scheduled_date].to_s == @delivery_run.scheduled_date.to_s
      @delivery_run.route_publication&.use_manual!
      @delivery_run.assign_attributes(run_params.except(:driver_id, :status))
      @delivery_run.driver = selected_driver
      assign_routing_options
      @delivery_run.status = :draft
      @delivery_run.name = generated_name if @delivery_run.name.blank?
      @delivery_run.save!
      current_ids = @delivery_run.delivery_orders.pluck(:id).map(&:to_s)
      (current_ids - @selected_ids).each { |id| DeliveryRunPlanner.remove(company: Current.company, delivery_run: @delivery_run, order_id: id) }
      DeliveryRunPlanner.call(company: Current.company, delivery_run: @delivery_run, order_ids: @selected_ids)
      ordered_visits = @selected_ids.filter_map { |id| Current.company.delivery_orders.find(id).visit_id }.uniq
      remaining_visits = @delivery_run.visits.pluck(:id) - ordered_visits
      DeliveryRunReorderer.call(company: Current.company, delivery_run: @delivery_run, visit_ids: ordered_visits + remaining_visits) if ordered_visits.any?
      proposal = RouteOptimizationProposal.request!(user: Current.user, run: @delivery_run, settings: optimization_settings) if params[:planning_action] == "optimize"
    end
    redirect_to(proposal ? delivery_run_optimization_proposal_path(@delivery_run, proposal) : delivery_run_path(@delivery_run), notice: proposal ? "Propuesta solicitada. La hoja sigue en borrador." : "Borrador actualizado.", status: :see_other)
  rescue Osrm::Client::Error, ActiveRecord::RecordInvalid, ArgumentError => error
    @delivery_run.errors.add(:base, error.message)
    load_available_orders
    render :new, status: :unprocessable_entity
  end

  def available
    @selected_ids = []
    @delivery_run = Current.company.delivery_runs.new(scheduled_date: params[:date])
    load_available_orders
    render partial: params[:mode] == "multi" ? "available_orders" : "planner_orders"
  end

  def create_optimized
    runs = OptimizedDeliveryRunPlanner.call(company: Current.company, token: params[:proposal_token], name: run_params[:name].to_s, status: run_params[:status].to_s)
    redirect_to delivery_runs_path(date: runs.first.scheduled_date), notice: "Se guardaron #{runs.size} hojas de ruta.", status: :see_other
  rescue Osrm::Client::Error, ActiveRecord::RecordInvalid, ArgumentError => error
    redirect_to daily_planning_path, alert: error.message, status: :see_other
  end

  def show
    @visits = @delivery_run.visits.includes(:delivery_items, :confirmed_by, delivery_orders: [ :delivery_order_items, :rescheduled_order ])
    load_available_orders if @delivery_run.editable?
  end

  def load_plan
    @load_rows = DeliveryRunLoadPlan.new(run: @delivery_run).rows
    respond_to do |format|
      format.html
      format.csv do
        require "csv"
        safe = ->(text) { text.to_s.match?(/\A[\s]*[=+@-]/) ? "'#{text}" : text.to_s }
        csv = CSV.generate(headers: true) do |output|
          output << [ "Producto", "Unidad", "Cantidad para cargar", "Pedidos", "IDs de pedidos" ]
          @load_rows.each { |row| output << [ safe.call(row.description), safe.call(row.unit), row.quantity.to_s("F"), row.order_count, row.order_ids.join("; ") ] }
        end
        send_data csv, type: "text/csv; charset=utf-8", filename: "carga-hoja-#{@delivery_run.id}.csv"
      end
    end
  end

  def edit
  end

  def update
    Current.company.with_lock do
      @delivery_run.reload
      @delivery_run.assign_attributes(run_params.except(:driver_id))
      @delivery_run.driver = selected_driver if run_params.key?(:driver_id)
      @delivery_run.save!
    end
    redirect_to delivery_run_path(@delivery_run), notice: "Hoja de ruta actualizada.", status: :see_other
  rescue ActiveRecord::RecordInvalid => error
    @delivery_run.errors.add(:base, error.message)
    render :edit, status: :unprocessable_entity
  end

  def add_orders
    DeliveryRunPlanner.call(company: Current.company, delivery_run: @delivery_run, order_ids: Array(params[:order_ids]))
    redirect_to delivery_run_path(@delivery_run), notice: "Entregas agregadas.", status: :see_other
  rescue ActiveRecord::RecordInvalid, ArgumentError => error
    redirect_to delivery_run_path(@delivery_run), alert: error.message, status: :see_other
  end

  def remove_order
    DeliveryRunPlanner.remove(company: Current.company, delivery_run: @delivery_run, order_id: params[:order_id])
    redirect_to delivery_run_path(@delivery_run), notice: "Entrega pendiente de planificación nuevamente.", status: :see_other
  rescue ActiveRecord::RecordInvalid, ArgumentError => error
    redirect_to delivery_run_path(@delivery_run), alert: error.message, status: :see_other
  end

  def reorder
    DeliveryRunReorderer.call(company: Current.company, delivery_run: @delivery_run, visit_ids: params[:visit_ids])
    redirect_to delivery_run_path(@delivery_run), notice: "Orden de paradas actualizado.", status: :see_other
  rescue ActiveRecord::RecordInvalid, ArgumentError => error
    redirect_to delivery_run_path(@delivery_run), alert: error.message, status: :see_other
  end

  private

  def set_run
    @delivery_run = Current.company.delivery_runs.find(params[:id])
  end

  def load_available_orders
    scope = Current.company.delivery_orders.pending.where(scheduled_date: @delivery_run.scheduled_date)
    scope = if @delivery_run.persisted? && action_name.in?(%w[plan save_plan])
      scope.where(visit_id: nil).or(scope.where(visit_id: @delivery_run.visits.select(:id)))
    else
      scope.where(visit_id: nil)
    end
    @available_orders = scope.includes(:customer, :delivery_order_items).order(:preferred_time, :id)
  end

  def load_drivers
    directory = Current.company.users.driver
    @drivers = directory.active
    @drivers = @drivers.or(directory.where(id: @delivery_run.driver_id)) if @delivery_run&.driver_id
    @drivers = @drivers.alphabetical
  end

  def selected_driver
    @drivers.find(run_params[:driver_id]) if run_params[:driver_id].present?
  end

  def selected_order_ids
    selected = Array(params[:order_ids]).reject(&:blank?).map(&:to_s).uniq
    ordered = Array(params[:ordered_order_ids]).reject(&:blank?).map(&:to_s)
    return selected if ordered.empty?
    raise ArgumentError, "La selección cambió; revisá las entregas y su orden" unless selected.sort == ordered.sort
    ordered
  end

  def run_params
    params.expect(delivery_run: [ :name, :scheduled_date, :driver_id, :vehicle_id, :status, :vehicle_label ])
  end

  def generated_name
    cities = Current.company.delivery_orders.where(id: @selected_ids).joins(:customer).distinct.pluck("customers.city").sort
    zone = cities.one? ? cities.first : (cities.empty? ? "Sin zona" : "Varias zonas")
    "#{zone} · #{@delivery_run.driver&.name || 'Sin repartidor'} · #{@delivery_run.scheduled_date&.strftime('%d/%m/%Y')}"
  end

  def optimization_settings
    params.fetch(:optimization, ActionController::Parameters.new).permit(:origin, :departure, :return_to_depot).to_h
  end

  def assign_routing_options
    options = optimization_settings
    @delivery_run.planning_departure = options["departure"] if options.key?("departure")
    @delivery_run.routing_origin = options["origin"] == "open" ? "open" : "company" if options["origin"].present?
    @delivery_run.routing_return_to_depot = ActiveModel::Type::Boolean.new.cast(options["return_to_depot"]) if options.key?("return_to_depot")
  end
end
