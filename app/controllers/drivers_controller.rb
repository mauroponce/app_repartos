class DriversController < ManagementController
  layout "admin_v2", only: %i[index new create edit update]
  before_action :set_filters, only: [ :index, :autocomplete ]
  before_action :set_driver, only: [ :show, :edit, :update, :destroy, :link_profile ]

  def index
    load_v2_directory
    render :index, formats: :html if request.format.turbo_stream?
  end

  def autocomplete
    response.headers["Cache-Control"] = "private, no-store"
    matches = @query.present? ? filtered_drivers.limit(8).pluck(:name, :email_address, :phone) : []
    render json: matches.map { |name, email, phone| { name: name, contact: email, city: phone } }
  end

  def new
    @driver = Current.company.users.driver.new
    @driver.display_color = DriverSettings::COLORS.find { |color| !Current.company.users.driver.exists?(display_color: color) } || DriverSettings::COLORS.first
    @work_days = default_work_days
    @planning_return = planning_return_path
    load_v2_directory
  end

  def create
    attributes = driver_params.to_h.symbolize_keys.except(:password, :password_confirmation)
    invalid_status = attributes.key?(:status) && attributes[:status] != "active"
    @driver = Current.company.users.new(role: :driver, status: :active)
    if invalid_status
      @driver.assign_attributes(attributes.except(:status))
      @driver.errors.add(:status, "debe ser Activo")
      return render_v2_errors(:new)
    end
    DriverSettings.save!(company: Current.company, driver: @driver,
      attributes: attributes.except(:status), work_days: raw_work_days || default_work_days)
    redirect_to planning_return_path || drivers_path(date: params[:date]), notice: "Conductor guardado.", status: :see_other
  rescue ArgumentError, ActiveRecord::RecordInvalid, ActiveRecord::RecordNotUnique => error
    @driver.errors.add(:base, error.message) if @driver.errors.empty?
    render_v2_errors(:new)
  end

  def show
    @delivery_runs = @driver.delivery_runs.order(scheduled_date: :desc, id: :desc).limit(5)
    @profile_date = Date.iso8601(params[:date].to_s) if params[:date].present?
    @profile_date ||= Current.company.local_date
    @profile_candidates = if @driver.active? && !Current.company.driver_profiles.where(user_id: @driver.id).exists?
      Current.company.driver_profiles.where(user_id: nil, active: true).order(:name, :id).to_a
    else
      []
    end
    @profile_order_counts = Current.company.delivery_orders.pending.where(scheduled_date: @profile_date, visit_id: nil,
      driver_profile_id: @profile_candidates.map(&:id)).group(:driver_profile_id).count
  rescue Date::Error
    @profile_date = Current.company.local_date
    @profile_candidates = []
    @profile_order_counts = {}
  end

  def link_profile
    profile = DriverProfileLinker.call(actor: Current.user, driver_id: @driver.id, profile_id: params[:profile_id], revision: params[:profile_revision])
    redirect_to driver_path(@driver, date: params[:date]), notice: "Perfil «#{profile.name}» vinculado. Sus próximos pedidos se sugerirán al planificar; las rutas existentes no cambiaron.", status: :see_other
  rescue ArgumentError, ActiveRecord::RecordInvalid, ActiveRecord::RecordNotFound, ActiveRecord::RecordNotUnique => error
    redirect_to driver_path(@driver, date: params[:date]), alert: error.message, status: :see_other
  end

  def edit
    @work_days = work_days_for(@driver)
    load_v2_directory
  end

  def update
    attributes = driver_params.to_h.symbolize_keys
    attributes = attributes.except(:password, :password_confirmation) if attributes[:password].blank? && attributes[:password_confirmation].blank?
    DriverSettings.save!(company: Current.company, driver: @driver,
      attributes: attributes, work_days: raw_work_days)
    redirect_to drivers_path(date: params[:date]), notice: "Conductor actualizado.", status: :see_other
  rescue ArgumentError, ActiveRecord::RecordInvalid, ActiveRecord::RecordNotUnique => error
    @driver.errors.add(:base, error.message) if @driver.errors.empty?
    render_v2_errors(:edit)
  end

  def destroy
    if @driver.destroy
      redirect_to drivers_path, notice: "Repartidor eliminado correctamente.", status: :see_other
    else
      redirect_to driver_path(@driver), alert: "No se puede eliminar un repartidor con repartos asociados. Podés cambiar su estado a inactivo.", status: :see_other
    end
  rescue ActiveRecord::InvalidForeignKey
    redirect_to driver_path(@driver), alert: "El repartidor tiene repartos asociados. Podés cambiar su estado a inactivo.", status: :see_other
  end

  private

  def load_v2_directory
    @v2_page = :people
    @date = params[:date].present? ? Date.iso8601(params[:date]) : Current.company.local_date
    @drivers = Current.company.users.driver.active.alphabetical.includes(:usual_vehicle, :driver_work_periods).to_a
    @working_count = @drivers.count { |driver| driver.driver_work_periods.any? { |period| period.weekday == @date.cwday } }
    @projection = PlanningOccurrences.new(company: Current.company, from: @date, to: @date)
  rescue Date::Error
    raise ActionController::BadRequest, "Fecha inválida"
  end

  def default_work_days
    (1..7).to_h { |day| [ day.to_s, { "enabled" => day <= 5 ? "1" : "0", "start" => "08:00", "end" => "17:00" } ] }
  end

  def work_days_for(driver)
    periods = driver.driver_work_periods.index_by(&:weekday)
    (1..7).to_h do |day|
      period = periods[day]
      [ day.to_s, { "enabled" => period ? "1" : "0",
        "start" => period ? "%02d:%02d" % [ period.starts_at_minute / 60, period.starts_at_minute % 60 ] : "08:00",
        "end" => period ? "%02d:%02d" % [ period.ends_at_minute / 60, period.ends_at_minute % 60 ] : "17:00" } ]
    end
  end

  def raw_work_days
    params[:work_days]&.to_unsafe_h
  end

  def render_v2_errors(view)
    @work_days = raw_work_days || (view == :new ? default_work_days : work_days_for(@driver))
    @planning_return = planning_return_path if view == :new
    load_v2_directory
    render view, status: :unprocessable_entity
  end

  def planning_return_path
    return if params[:planning_date].blank?
    date = Date.iso8601(params[:planning_date].to_s)
    daily_planning_path(date: [ date, Current.company.local_date ].max)
  rescue Date::Error
    nil
  end

  def set_filters
    @query = params[:q].to_s.strip.first(120)
    @status = if action_name == "index" && !params.key?(:status)
      "active"
    else
      params[:status].presence_in(User.statuses.keys)
    end
  end

  def filtered_drivers
    scope = Current.company.users.driver.alphabetical
    scope = scope.search(@query) if @query.present?
    scope = scope.where(status: @status) if @status
    scope
  end

  def set_driver
    @driver = Current.company.users.driver.find(params[:id])
  end

  def driver_params
    params.expect(driver: [ :name, :email_address, :phone, :status, :display_color, :usual_vehicle_id, :password, :password_confirmation ])
  end

  def render_create_errors
    @inactive_duplicate = Current.company.users.driver.inactive.find_by(email_address: @driver.email_address) if @driver.errors.of_kind?(:email_address, :taken)
    @driver.password = nil
    @driver.password_confirmation = nil
    render :new, status: :unprocessable_entity
  end
end
