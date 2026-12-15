class CustomersController < ApplicationController
  layout "admin_v2", only: [ :index, :new, :create, :edit, :update, :order ]
  before_action(only: [ :index, :new, :create, :edit, :update, :order ]) { @v2_page = :clients }
  before_action :require_customer_management
  before_action :set_filters, only: [ :index, :autocomplete ]
  before_action :set_customer, only: [ :show, :edit, :update, :order ]
  before_action :load_products, only: [ :new, :create, :edit, :update, :order ]
  before_action :load_v2_directory, only: [ :index, :new, :create, :edit, :update, :order ]

  def index
    if params[:quick_customer_id].present? && (customer = Current.company.customers.active.find_by(id: params[:quick_customer_id]))
      return redirect_to order_customer_path(customer), status: :see_other
    end
    render :index, formats: :html if request.format.turbo_stream?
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
      return_path = if params[:return_to_order] == "1"
        @planning_return ? daily_planning_path(date: planning_date, quick_customer_id: @customer.id) : customers_path(quick_customer_id: @customer.id)
      else
        @planning_return || customers_path
      end
      redirect_to return_path,
        notice: (@customer.routing_location? ? "Cliente guardado." : "Cliente guardado · Falta marcar el punto para calcular el recorrido."), status: :see_other
    else
      render :new, status: :unprocessable_entity
    end
  end

  def show
    redirect_to edit_customer_path(@customer), status: :see_other
  end

  def order
    raise ActiveRecord::RecordNotFound unless @customer.active?
    @order_date = begin
      Date.iso8601(params[:date].to_s)
    rescue Date::Error
      Current.company.local_date
    end
    @order_date = Current.company.local_date if @order_date < Current.company.local_date
    @order_day = QuickStopDay.call(company: Current.company, customer: @customer, date: @order_date)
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
      redirect_to @planning_return || customers_path, notice: "Cliente actualizado correctamente.", status: :see_other
    else
      render :edit, status: :unprocessable_entity
    end
  end

  private

  def load_v2_directory
    @customers = Current.company.customers.includes(:company, :delivery_schedules).to_a.sort_by do |customer|
      [ Geocoding::Address.fold(customer.name), Geocoding::Address.fold(customer.address), customer.id ]
    end
  end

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
