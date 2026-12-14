class CustomersController < ApplicationController
  before_action :require_customer_management
  before_action :set_filters, only: [ :index, :autocomplete ]
  before_action :set_customer, only: [ :show, :edit, :update ]
  before_action :load_products, only: [ :new, :create, :edit, :update ]

  def index
    @date = Current.company.local_date
    @drafts = []
    @quick_customer = Current.company.customers.active.find_by(id: params[:quick_customer_id]) if params[:quick_customer_id].present?
    directory = Current.company.customers
    @total = directory.count
    @active = directory.active.count
    @cities = directory.distinct.count(:city)
    @inactive = directory.inactive.count
    sort_columns = { "name" => "LOWER(customers.name) COLLATE \"es-x-icu\"", "contact" => "LOWER(customers.contact) COLLATE \"es-x-icu\"",
      "address" => "LOWER(customers.address) COLLATE \"es-x-icu\"", "phone" => "LOWER(customers.phone) COLLATE \"es-x-icu\"", "status" => "customers.status" }
    @sort = params[:sort].presence_in(sort_columns.keys) || "name"
    @direction = params[:direction] == "desc" ? "desc" : "asc"
    column = Arel.sql(sort_columns.fetch(@sort))
    filtered = filtered_customers.reorder((@direction == "desc" ? column.desc : column.asc).nulls_last, :id)
    @filtered_count = filtered.count
    @pages = [ (@filtered_count / 25.0).ceil, 1 ].max
    @page = params[:page].to_i.clamp(1, @pages)
    @customers = filtered.includes(:delivery_schedules).limit(25).offset((@page - 1) * 25)
    respond_to do |format|
      format.html
      format.turbo_stream do
        if request.query_parameters.empty? || params[:quick_customer_id].present?
          render :index, formats: :html, content_type: "text/html"
        else
          render :index, formats: :turbo_stream
        end
      end
    end
  end

  def autocomplete
    response.headers["Cache-Control"] = "private, no-store"
    matches = @query.present? ? filtered_customers.limit(8).pluck(:name, :contact, :city) : []
    render json: matches.map { |name, contact, city| { name: name, contact: contact, city: city } }
  end

  def new
    @customer = Current.company.customers.new
    @planning_return = planning_return_path
    @weekly = CustomerWeeklySettings.form_data(customer: @customer, date: planning_date, group_key: params[:weekly_group])
  end

  def create
    @planning_return = planning_return_path
    @customer = Current.company.customers.new(customer_params)
    @weekly = weekly_payload || CustomerWeeklySettings.form_data(customer: @customer, date: planning_date, group_key: params[:weekly_group])
    created = begin
      Current.company.with_lock do
        if (duplicate = QuickStopCreator.duplicate_candidates(company: Current.company, attributes: customer_params.to_h).first)
          @duplicate_customer = duplicate
          @customer.errors.add(:base, "Ya existe un cliente parecido. Revisalo antes de crear otro.")
          false
        elsif @customer.save(context: :geocoded)
          CustomerWeeklySettings.new(company: Current.company, customer: @customer, data: @weekly).apply! if weekly_payload
          true
        else
          false
        end
      end
    rescue ArgumentError, ActiveRecord::RecordInvalid => error
      @customer.errors.add(:base, error.message)
      false
    end
    if created
      redirect_to (params[:return_to_order] == "1" ? customers_path(quick_customer_id: @customer.id) : @planning_return || customer_path(@customer, created: "1", planning_date: params[:planning_date], planning_driver_id: params[:planning_driver_id])),
        notice: (@customer.routing_location? ? "Cliente guardado." : "Cliente guardado · Falta marcar el punto para calcular el recorrido."), status: :see_other
    else
      render :new, status: :unprocessable_entity
    end
  end

  def show
    @created_date = begin
      [ params[:planning_date].present? ? Date.iso8601(params[:planning_date].to_s) : Current.company.local_date,
        Current.company.local_date ].max
    rescue Date::Error
      Current.company.local_date
    end
    @created_driver_id = Current.company.users.active.driver.find_by(id: params[:planning_driver_id])&.id if params[:planning_driver_id].present?
    @delivery_schedules = @customer.delivery_schedules.includes(:delivery_schedule_items).order(:weekday, :preferred_time, :id)
    @upcoming_orders = @customer.delivery_orders.where(scheduled_date: Current.company.local_date..).where.not(status: :cancelled).order(:scheduled_date, :id).limit(5)
    @recent_orders = @customer.delivery_orders.where(scheduled_date: ...Current.company.local_date).order(scheduled_date: :desc, id: :desc).limit(5)
  end

  def edit
    @planning_return = planning_return_path
    @weekly = CustomerWeeklySettings.form_data(customer: @customer, date: planning_date, group_key: params[:weekly_group])
  end

  def update
    @planning_return = planning_return_path
    @weekly = weekly_payload || CustomerWeeklySettings.form_data(customer: @customer, date: planning_date, group_key: params[:weekly_group])
    @customer.assign_attributes(customer_params)
    context = @customer.location_verification == "pending" && !@customer.located? ? nil : :geocoded
    saved = begin
      Current.company.with_lock do
        if @customer.save(context: context)
          CustomerWeeklySettings.new(company: Current.company, customer: @customer, data: @weekly).apply! if weekly_payload && params.dig(:weekly, :changed) == "1"
          true
        else
          false
        end
      end
    rescue ArgumentError, ActiveRecord::RecordInvalid => error
      @customer.errors.add(:base, error.message)
      false
    end
    if saved
      redirect_to @planning_return || customer_path(@customer), notice: "Cliente actualizado correctamente.", status: :see_other
    else
      render :edit, status: :unprocessable_entity
    end
  end

  private

  def load_products
    @products = Current.company.products.active.alphabetical
  end

  def planning_date
    Date.iso8601(params[:planning_date].to_s)
  rescue Date::Error
    Current.company.local_date
  end

  def weekly_payload
    return unless params.key?(:weekly)
    params[:weekly].is_a?(ActionController::Parameters) ? params[:weekly].to_unsafe_h : nil
  end

  def planning_return_path
    return if params[:planning_date].blank?

    date = Date.iso8601(params[:planning_date].to_s)
    driver_id = params[:planning_driver_id].presence
    driver_id = Current.company.users.active.driver.find_by(id: driver_id)&.id if driver_id
    daily_planning_path(date: date, driver_id: driver_id)
  rescue Date::Error
    nil
  end

  def set_filters
    @query = params[:q].to_s.strip.first(120)
    @status = if action_name == "index" && !params.key?(:status)
      "active"
    else
      params[:status].presence_in(Customer.statuses.keys)
    end
  end

  def filtered_customers
    scope = CustomerLookup.scope(company: Current.company, query: @query).alphabetical
    scope = scope.where(status: @status) if @status
    scope
  end

  def set_customer
    @customer = Current.company.customers.find(params[:id])
  end

  def require_customer_management
    render "errors/forbidden", layout: "authentication", status: :forbidden unless Current.user.manages_customers?
  end

  def customer_params
    params.expect(customer: [ :external_code, :name, :contact, :phone, :email, :address, :city, :notes, :status, :latitude, :longitude, :location_confirmed,
      :usual_preferred_time, :usual_window_start, :usual_window_end ])
  end
end
