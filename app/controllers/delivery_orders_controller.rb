class DeliveryOrdersController < ManagementController
  before_action :set_order, only: [ :show, :edit, :update, :cancel, :reschedule ]
  before_action :load_options, only: [ :new, :create, :edit, :update ]

  def index
    orders = Current.company.delivery_orders.includes(:delivery_order_items, :rescheduled_order, visit: :delivery_run)
    orders = orders.where(scheduled_date: params[:date]) if params[:date].present?
    orders = orders.where(customer_id: params[:customer_id]) if params[:customer_id].present?
    orders = orders.where(visit_id: Current.company.visits.where(delivery_run_id: params[:delivery_run_id]).select(:id)) if params[:delivery_run_id].present?
    orders = case params[:status]
    when "unplanned" then orders.unplanned
    when "assigned" then orders.pending.where.not(visit_id: nil)
    when "intervention" then orders.requiring_intervention
    when "pending", "completed", "needs_attention", "cancelled" then orders.where(status: params[:status])
    else orders
    end
    if params[:q].present?
      orders = orders.where("delivery_orders.customer_name ILIKE :q OR EXISTS (SELECT 1 FROM delivery_order_items WHERE delivery_order_items.delivery_order_id = delivery_orders.id AND delivery_order_items.description ILIKE :q)", q: "%#{DeliveryOrder.sanitize_sql_like(params[:q].strip)}%")
    end
    @delivery_orders = paginate(orders.order(:scheduled_date, :preferred_time, :id))
    @customers = Current.company.customers.alphabetical.limit(100)
    @runs = Current.company.delivery_runs.order(scheduled_date: :desc, id: :desc)
  end

  def new
    kind = params[:operation_kind] == "visit" ? "visit" : "delivery"
    @delivery_order = Current.company.delivery_orders.new(scheduled_date: params[:date].presence || Current.company.local_date,
      operation_kind: kind, load_units: kind == "visit" ? 0 : 1)
    if params[:customer_id].present?
      customer = Current.company.customers.active.find(params[:customer_id])
      @delivery_order.customer = customer
      @delivery_order.assign_attributes(preferred_time: customer.usual_preferred_time, window_start: customer.usual_window_start, window_end: customer.usual_window_end)
    end
    @delivery_order.delivery_order_items.build if @delivery_order.delivery_kind?
  end

  def create
    @delivery_order = Current.company.delivery_orders.new(order_params)
    if @delivery_order.save
      redirect_to delivery_order_path(@delivery_order), notice: "Entrega creada. Ya podés incluirla en una hoja de ruta.", status: :see_other
    else
      render :new, status: :unprocessable_entity
    end
  end

  def show
    @items = @delivery_order.delivery_order_items.includes(:delivery_item)
  end

  def edit
    redirect_to delivery_order_path(@delivery_order), alert: "La entrega ya no admite cambios." unless @delivery_order.editable?
  end

  def update
    DeliveryOrderEditor.call(order: @delivery_order, attributes: order_params)
    redirect_to delivery_order_path(@delivery_order), notice: "Entrega actualizada.", status: :see_other
  rescue ActiveRecord::RecordInvalid, ArgumentError => error
    @delivery_order.errors.add(:base, error.message)
    render :edit, status: :unprocessable_entity
  end

  def cancel
    DeliveryOrderEditor.call(order: @delivery_order, cancel: true)
    redirect_to delivery_order_path(@delivery_order), notice: "Entrega cancelada.", status: :see_other
  rescue ActiveRecord::RecordInvalid, ArgumentError => error
    redirect_to delivery_order_path(@delivery_order), alert: error.message, status: :see_other
  end

  def generate
    date = Date.iso8601(params[:date].to_s)
    orders = DeliveryOrderGenerator.call(company: Current.company, date: date)
    redirect_to delivery_orders_path(date: date), notice: "Programaciones procesadas: #{orders.count(&:delivery_kind?)} entregas y #{orders.count(&:visit_kind?)} visitas recurrentes para la fecha. Los reintentos conservan las existentes.", status: :see_other
  rescue Date::Error, ActiveRecord::RecordInvalid => error
    redirect_to delivery_orders_path, alert: "No se pudieron generar las entregas: #{error.message}", status: :see_other
  end

  def reschedule
    replacement = DeliveryOrderRescheduler.call(company: Current.company, order_id: @delivery_order.id, date: params[:date])
    redirect_to delivery_order_path(replacement), notice: "Entrega reprogramada. Ya podés planificarla en una nueva hoja.", status: :see_other
  rescue ArgumentError, ActiveRecord::RecordInvalid => error
    redirect_to delivery_order_path(@delivery_order), alert: error.message, status: :see_other
  end

  private

  def set_order
    @delivery_order = Current.company.delivery_orders.find(params[:id])
  end

  def load_options
    selected = @delivery_order&.customer_id || params[:customer_id] || params.dig(:delivery_order, :customer_id)
    @customers = Current.company.customers.active.order(:name, :id).limit(8).to_a
    if selected.present? && @customers.none? { |customer| customer.id.to_s == selected.to_s }
      customer = Current.company.customers.find_by(id: selected)
      @customers << customer if customer
    end
    ids = @delivery_order ? @delivery_order.delivery_order_items.map(&:product_id) : []
    @products = Current.company.products.active.order(:name, :id).limit(8).to_a
    @products += Current.company.products.where(id: ids.compact).where.not(id: @products.map(&:id)).to_a
  end

  def order_params
    params.expect(delivery_order: [ :customer_id, :operation_kind, :scheduled_date, :preferred_time, :window_start, :window_end, :notes, :load_units, :service_minutes,
      delivery_order_items_attributes: [ [ :id, :product_id, :description, :quantity, :unit, :position, :_destroy ] ] ])
  end
end
