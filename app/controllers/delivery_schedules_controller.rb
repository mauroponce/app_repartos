class DeliverySchedulesController < ManagementController
  before_action :set_customer
  before_action :set_schedule, only: [ :edit, :update, :manage, :omit, :generated, :apply_generated ]
  before_action :load_products, only: [ :new, :create, :edit, :update ]

  def new
    @delivery_schedule = @customer.delivery_schedules.new(company: Current.company, weekday: 1, starts_on: Current.company.local_date)
    @delivery_schedule.delivery_schedule_items.build
  end

  def create
    @delivery_schedule = @customer.delivery_schedules.new(schedule_params.merge(company: Current.company))
    if @delivery_schedule.save
      redirect_to customer_path(@customer), notice: "Programación creada correctamente.", status: :see_other
    else
      render :new, status: :unprocessable_entity
    end
  end

  def edit
    @weekdays = DeliveryScheduleGroupEditor.members(company: Current.company, schedule: @delivery_schedule).current_weekdays.pluck(:weekday)
  end

  def generated
    members = DeliveryScheduleGroupEditor.members(company: Current.company, schedule: @delivery_schedule).select(:id)
    scope = Current.company.delivery_orders.where(delivery_schedule_id: members).where("scheduled_date > ?", Current.company.local_date)
    @total = scope.count
    @pages = [ (@total / 50.0).ceil, 1 ].max
    @page = params[:page].to_i.clamp(1, @pages)
    @orders = scope.includes(:visit, :delivery_schedule, :delivery_order_items).order(:scheduled_date, :id).limit(50).offset((@page - 1) * 50)
  end

  def apply_generated
    rows = params.fetch(:orders, ActionController::Parameters.new)
    raise ArgumentError, "Selección inválida" unless rows.is_a?(ActionController::Parameters)
    selected = rows.each_pair.filter_map do |id, row|
      next unless row.is_a?(ActionController::Parameters) && row[:selected] == "1"
      [ id, row[:revision] ]
    end.to_h
    count = GeneratedRecurrenceUpdater.call(company: Current.company, schedule: @delivery_schedule,
      schedule_revision: params[:schedule_revision], orders: selected)
    redirect_to generated_customer_delivery_schedule_path(@customer, @delivery_schedule),
      notice: "#{count} ocurrencias futuras actualizadas desde la programación.", status: :see_other
  rescue ArgumentError, ActiveRecord::RecordInvalid, ActiveRecord::RecordNotFound => error
    redirect_to generated_customer_delivery_schedule_path(@customer, @delivery_schedule), alert: error.message, status: :see_other
  end

  def update
    @weekdays = Array(params[:weekdays]).map(&:to_i) if @delivery_schedule.group_key.present?
    if params[:weekdays]
      DeliveryScheduleGroupEditor.call(company: Current.company, schedule: @delivery_schedule,
        attributes: schedule_params.to_h.symbolize_keys, weekdays: params[:weekdays])
      redirect_to generated_customer_delivery_schedule_path(@customer, @delivery_schedule), notice: "Programación actualizada. Revisá las ocurrencias futuras ya generadas y elegí cuáles actualizar.", status: :see_other
    elsif @delivery_schedule.update(schedule_params)
      redirect_to generated_customer_delivery_schedule_path(@customer, @delivery_schedule), notice: "Programación actualizada. Revisá las ocurrencias futuras ya generadas y elegí cuáles actualizar.", status: :see_other
    else
      render :edit, status: :unprocessable_entity
    end
  rescue ArgumentError, ActiveRecord::RecordInvalid => error
    @delivery_schedule.errors.add(:base, error.message)
    @weekdays ||= DeliveryScheduleGroupEditor.members(company: Current.company, schedule: @delivery_schedule).current_weekdays.pluck(:weekday) if @delivery_schedule.group_key.present?
    render :edit, status: :unprocessable_entity
  end

  def manage
    action = params[:schedule_action]
    raise ArgumentError, "Acción inválida" unless action.in?(%w[pause resume finish])
    Current.company.with_lock do
      raise ArgumentError, "La programación finalizada no se puede reactivar" if action == "resume" && DeliveryScheduleGroupEditor.members(company: Current.company, schedule: @delivery_schedule).where.not(finished_at: nil).exists?
      DeliveryScheduleGroupEditor.members(company: Current.company, schedule: @delivery_schedule).each do |row|
        next if row.retired?
        row.update!(action == "finish" ? { active: false, finished_at: Time.current } : { active: action == "resume" })
      end
    end
    redirect_to customer_path(@customer), notice: "Programación actualizada. Las ocurrencias existentes conservan su estado.", status: :see_other
  rescue ArgumentError, ActiveRecord::RecordInvalid => error
    redirect_to customer_path(@customer), alert: error.message, status: :see_other
  end

  def omit
    date = Date.iso8601(params[:date].to_s)
    raise ArgumentError, "Elegí una fecha futura" unless date > Current.company.local_date
    Current.company.with_lock do
      schedule = DeliveryScheduleGroupEditor.members(company: Current.company, schedule: @delivery_schedule).find_by!(weekday: date.cwday)
      order = Current.company.delivery_orders.find_by(delivery_schedule: schedule, scheduled_date: date)
      raise ArgumentError, "La ocurrencia ya está en una hoja publicada o ejecutada" if order && !order.editable?
      Current.company.delivery_schedule_exceptions.find_or_create_by!(delivery_schedule: schedule, scheduled_date: date)
      DeliveryOrderEditor.call(order: order, cancel: true) if order&.pending?
    end
    redirect_to customer_path(@customer), notice: "Ocurrencia omitida. El generador no volverá a crearla.", status: :see_other
  rescue ArgumentError, Date::Error, ActiveRecord::RecordInvalid, ActiveRecord::RecordNotFound => error
    redirect_to customer_path(@customer), alert: error.message, status: :see_other
  end

  private

  def set_customer
    @customer = Current.company.customers.find(params[:customer_id])
  end

  def set_schedule
    @delivery_schedule = @customer.delivery_schedules.find(params[:id])
  end

  def load_products
    existing_ids = @delivery_schedule&.delivery_schedule_items&.pluck(:product_id) || []
    @products = Current.company.products.where(active: true).or(Current.company.products.where(id: existing_ids)).alphabetical
  end

  def schedule_params
    params.expect(delivery_schedule: [ :weekday, :operation_kind, :preferred_time, :window_start, :window_end, :starts_on, :ends_on, :active, :notes,
      delivery_schedule_items_attributes: [ [ :id, :product_id, :description, :quantity, :unit, :position, :_destroy ] ] ])
  end
end
