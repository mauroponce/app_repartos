class DeliveryRunsController < ManagementController
  before_action :set_run, only: [ :show, :edit, :update, :add_orders, :remove_order, :reorder, :load_plan, :print_sheet ]
  before_action :load_drivers, only: [ :create, :edit, :update, :index, :multi ]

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
    optimize_requested = params[:planning_action] == "optimize" || params[:confirm_and_optimize] == "1"
    @delivery_run = Current.company.delivery_runs.new(run_params.except(:driver_id, :status))
    if run_params[:status].present? && run_params[:status] != "draft" && !optimize_requested
      raise ArgumentError, "Guardá un borrador y publicalo después de revisar la hoja"
    end
    @delivery_run.driver = selected_driver
    assign_routing_options
    @delivery_run.status = :draft
    @selected_ids = selected_order_ids
    @delivery_run.name = generated_name if @delivery_run.name.blank?
    proposal = nil
    Current.company.with_lock do
      DeliveryRunPlanner.call(company: Current.company, delivery_run: @delivery_run, order_ids: @selected_ids)
      if optimize_requested
        proposal = RouteOptimizationProposal.request!(user: Current.user, run: @delivery_run, settings: optimization_settings)
      end
    end
    destination = proposal ? delivery_run_optimization_proposal_path(@delivery_run, proposal) : delivery_run_path(@delivery_run)
    message = if proposal
      "Propuesta solicitada. La hoja sigue en borrador hasta que confirmes la publicación."
    else
      "Hoja guardada."
    end
    redirect_to destination, notice: message, status: :see_other
  rescue Osrm::Client::Error, ActiveRecord::RecordInvalid, ArgumentError => error
    @delivery_run.errors.add(:base, error.message)
    load_available_orders
    render :multi, status: :unprocessable_entity
  end

  def available
    @selected_ids = []
    @delivery_run = Current.company.delivery_runs.new(scheduled_date: params[:date])
    load_available_orders
    render partial: "available_orders"
  end

  def create_optimized
    runs = OptimizedDeliveryRunPlanner.call(company: Current.company, token: params[:proposal_token], name: run_params[:name].to_s, status: "draft")
    redirect_to daily_planning_path(date: runs.first.scheduled_date), notice: "Se guardaron #{runs.size} borradores. Revisá cada hoja antes de publicar.", status: :see_other
  rescue Osrm::Client::Error, ActiveRecord::RecordInvalid, ArgumentError => error
    redirect_to daily_planning_path, alert: error.message, status: :see_other
  end

  def show
    @visits = @delivery_run.visits.includes(:delivery_items, :confirmed_by, delivery_orders: [ :delivery_order_items, :rescheduled_order ])
  end

  def print_sheet
    @visits = @delivery_run.visits.order(:position, :id).includes(:customer, delivery_orders: :delivery_order_items)
    @load_rows = DeliveryRunLoadPlan.new(run: @delivery_run).rows
    @round = Current.company.delivery_runs.where(scheduled_date: @delivery_run.scheduled_date, driver_id: @delivery_run.driver_id)
      .where("id <= ?", @delivery_run.id).count
    render layout: false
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
      unless params[:run_revision].to_s == @delivery_run.updated_at.iso8601(6)
        raise ArgumentError, "La hoja cambió en otra sesión; revisá su estado antes de guardar"
      end
      candidate_driver = selected_driver if run_params[:driver_id].present?
      if run_params[:status].present? && run_params[:status] != @delivery_run.status
        raise ArgumentError, "El estado se cambia al publicar o registrar la ejecución, no desde este formulario"
      end
      if !@delivery_run.draft? && ((run_params.key?(:driver_id) && run_params[:driver_id].to_s != @delivery_run.driver_id.to_s) ||
          (run_params.key?(:vehicle_id) && run_params[:vehicle_id].to_s != @delivery_run.vehicle_id.to_s))
        raise ArgumentError, "Cambiá repartidor o vehículo desde Operaciones para registrar el motivo y la auditoría"
      end
      if !@delivery_run.draft? && ((run_params[:scheduled_date].present? && run_params[:scheduled_date].to_s != @delivery_run.scheduled_date.iso8601) ||
          (run_params.key?(:vehicle_label) && run_params[:vehicle_label].to_s != @delivery_run.vehicle_label.to_s))
        raise ArgumentError, "La fecha y el vehículo de una hoja publicada se revisan desde Operaciones"
      end
      @delivery_run.assign_attributes(run_params.except(:driver_id, :status))
      @delivery_run.driver = candidate_driver if run_params.key?(:driver_id)
      @delivery_run.save!
    end
    redirect_to delivery_run_path(@delivery_run), notice: "Hoja de ruta actualizada.", status: :see_other
  rescue ArgumentError, ActiveRecord::RecordInvalid => error
    @delivery_run.name = run_params[:name] if run_params[:name].present?
    @delivery_run.errors.add(:base, error.message)
    render :edit, status: :unprocessable_entity
  end

  def add_orders
    change_draft_run { DeliveryRunPlanner.call(company: Current.company, delivery_run: @delivery_run, order_ids: Array(params[:order_ids])) }
    redirect_to delivery_run_path(@delivery_run), notice: "Entregas agregadas.", status: :see_other
  rescue ActiveRecord::RecordInvalid, ArgumentError => error
    redirect_to delivery_run_path(@delivery_run), alert: error.message, status: :see_other
  end

  def remove_order
    change_draft_run { DeliveryRunPlanner.remove(company: Current.company, delivery_run: @delivery_run, order_id: params[:order_id]) }
    redirect_to delivery_run_path(@delivery_run), notice: "Entrega pendiente de planificación nuevamente.", status: :see_other
  rescue ActiveRecord::RecordInvalid, ArgumentError => error
    redirect_to delivery_run_path(@delivery_run), alert: error.message, status: :see_other
  end

  def reorder
    change_draft_run { DeliveryRunReorderer.call(company: Current.company, delivery_run: @delivery_run, visit_ids: params[:visit_ids]) }
    redirect_to delivery_run_path(@delivery_run), notice: "Orden de paradas actualizado.", status: :see_other
  rescue ActiveRecord::RecordInvalid, ArgumentError => error
    redirect_to delivery_run_path(@delivery_run), alert: error.message, status: :see_other
  end

  private

  def change_draft_run
    Current.company.with_lock do
      @delivery_run.reload.lock!
      raise ArgumentError, "La hoja publicada se modifica desde Operaciones, no como borrador" unless @delivery_run.draft?
      raise ArgumentError, "La hoja cambió; revisá su versión" unless params[:run_revision] == @delivery_run.updated_at.iso8601(6)
      yield
    end
  end

  def set_run
    @delivery_run = Current.company.delivery_runs.find(params[:id])
  end

  def load_available_orders
    scope = Current.company.delivery_orders.pending.where(scheduled_date: @delivery_run.scheduled_date)
    @available_orders = scope.where(visit_id: nil).includes(:customer, :delivery_order_items).order(:preferred_time, :id)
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
