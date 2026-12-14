class DriversController < ManagementController
  before_action :set_filters, only: [ :index, :autocomplete ]
  before_action :set_driver, only: [ :show, :edit, :update, :destroy, :link_profile ]

  def index
    created_id = flash[:driver_created_id]
    flash.delete(:driver_created_id)
    @created_driver = Current.company.users.driver.active.find_by(id: created_id) if created_id
    @has_customers = Current.company.customers.active.exists? if @created_driver
    @driver_access_url = if @created_driver
      Rails.env.production? ? repartidor_root_url(host: ENV.fetch("APP_HOST"), protocol: "https") : repartidor_root_url
    end
    directory = Current.company.users.driver
    @total = directory.count
    @active = directory.active.count
    @inactive = directory.inactive.count
    @assigned = Current.company.delivery_runs.where(status: [ :assigned, :in_progress ]).distinct.count(:driver_id)
    sort_columns = { "name" => 'LOWER(users.name) COLLATE "es-x-icu"', "email" => 'LOWER(users.email_address) COLLATE "es-x-icu"', "phone" => 'LOWER(users.phone) COLLATE "es-x-icu"', "runs" => "(SELECT COUNT(*) FROM delivery_runs WHERE delivery_runs.driver_id = users.id AND delivery_runs.company_id = users.company_id)", "status" => "users.status" }
    @sort = params[:sort].presence_in(sort_columns.keys) || "name"
    @direction = params[:direction] == "desc" ? "desc" : "asc"
    column = Arel.sql(sort_columns.fetch(@sort))
    filtered = filtered_drivers.reorder((@direction == "desc" ? column.desc : column.asc).nulls_last, :id)
    @filtered_count = filtered.count
    @pages = [ (@filtered_count / 25.0).ceil, 1 ].max
    @page = params[:page].to_i.clamp(1, @pages)
    @drivers = filtered.limit(25).offset((@page - 1) * 25)
    @run_counts = Current.company.delivery_runs.where(driver_id: @drivers.map(&:id)).group(:driver_id).count
    respond_to do |format|
      format.html
      format.turbo_stream { render :index, formats: (request.query_parameters.empty? ? :html : :turbo_stream) }
    end
  end

  def autocomplete
    response.headers["Cache-Control"] = "private, no-store"
    matches = @query.present? ? filtered_drivers.limit(8).pluck(:name, :email_address, :phone) : []
    render json: matches.map { |name, email, phone| { name: name, contact: email, city: phone } }
  end

  def new
    @driver = Current.company.users.driver.new
    @planning_return = planning_return_path
  end

  def create
    @planning_return = planning_return_path
    attributes = driver_params
    invalid_status = attributes.key?(:status) && attributes[:status] != "active"
    @driver = Current.company.users.new(attributes.except(:status).merge(role: :driver, status: :active))
    if invalid_status
      @driver.errors.add(:status, "debe ser Activo")
      return render_create_errors
    end
    if @driver.save
      flash[:driver_created_id] = @driver.id
      redirect_to @planning_return || drivers_path, notice: ("Repartidor guardado. Agregá un cliente para planificar." if @planning_return), status: :see_other
    else
      render_create_errors
    end
  rescue ActiveRecord::RecordNotUnique
    raise unless User.exists?(email_address: @driver.email_address)

    @driver.errors.add(:email_address, :taken)
    render_create_errors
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
  end

  def update
    attributes = driver_params
    attributes = attributes.except(:password, :password_confirmation) if attributes[:password].blank? && attributes[:password_confirmation].blank?
    if @driver.update(attributes)
      redirect_to driver_path(@driver), notice: "Repartidor actualizado correctamente.", status: :see_other
    else
      render :edit, status: :unprocessable_entity
    end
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
    params.expect(driver: [ :name, :email_address, :phone, :status, :password, :password_confirmation ])
  end

  def render_create_errors
    @inactive_duplicate = Current.company.users.driver.inactive.find_by(email_address: @driver.email_address) if @driver.errors.of_kind?(:email_address, :taken)
    @driver.password = nil
    @driver.password_confirmation = nil
    render :new, status: :unprocessable_entity
  end
end
