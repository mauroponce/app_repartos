class QuickStopsController < ManagementController
  before_action -> { response.headers["Cache-Control"] = "private, no-store" }

  def customers
    query = params[:q].to_s.strip.first(120)
    if params[:picker] == "1"
      page = params[:page].to_i.clamp(1, 10_000)
      scope = CustomerLookup.scope(company: Current.company, query: query, active_only: true).reorder(:name, :address, :city, :id)
      total = scope.count
      rows = scope.limit(30).offset((page - 1) * 30)
      return render json: { customers: rows.map { |row| customer_data(row).except(:phone) }, total: total,
        next_page: page * 30 < total ? page + 1 : nil }
    end
    rows = if query.length < 2
      CustomerLookup.scope(company: Current.company, query: query, active_only: true).order(:name, :id).limit(CustomerLookup::MAX_RESULTS)
    else
      CustomerLookup.results(company: Current.company, query: query)
    end
    render json: rows.map { |row| customer_data(row) }
  end

  def products
    query = params[:q].to_s.strip.first(120)
    return render json: [] if query.length < 2
    render json: Current.company.products.active.search(query).order(:name, :id).limit(8).map { |row| { id: row.id, name: row.name, sku: row.sku, unit: row.unit } }
  end

  def duplicates
    values = params.permit(:name, :address, :city, :phone, :external_code).to_h
    matches = QuickStopCreator.duplicate_candidates(company: Current.company, attributes: values)
    if matches.empty? && values["phone"].present?
      matches = Current.company.customers.where(phone: values["phone"].strip).order(:id).limit(5)
    end
    render json: matches.map { |row| customer_data(row) }
  end

  def drafts
    date = Date.iso8601(params[:date].to_s)
    rows = Current.company.delivery_runs.draft.where(scheduled_date: date).order(:id).limit(100)
    render json: rows.map { |run| { id: run.id, name: run.name, revision: run.updated_at.iso8601(6) } }
  rescue Date::Error
    render json: [], status: :unprocessable_entity
  end

  def day
    customer = Current.company.customers.active.find(params[:customer_id])
    date = Date.iso8601(params[:date].to_s)
    render json: QuickStopDay.call(company: Current.company, customer: customer, date: date)
  rescue Date::Error
    render json: { error: "Elegí una fecha válida." }, status: :unprocessable_entity
  end

  def create
    result = QuickStopCreator.call(user: Current.user, operation_id: params[:operation_id], attributes: stop_params.to_h)
    render json: { ok: true, result: result, redirect_url: daily_planning_path(date: result.fetch("scheduled_date"), run_id: result["run_id"]) }
  rescue QuickStopCreator::DuplicateCustomer => error
    render json: { error: error.message, duplicate: customer_data(error.customer) }, status: :conflict
  rescue WorkflowCommands::Conflict, WorkflowCommands::Forbidden, ArgumentError, Date::Error, ActiveRecord::RecordInvalid, ActiveRecord::RecordNotFound => error
    render json: { error: error.message }, status: :unprocessable_entity
  end

  private

  def customer_data(customer)
    { id: customer.id, name: customer.name, address: customer.address, city: customer.city, external_code: customer.external_code,
      phone: customer.phone, located: customer.routing_location?, active: customer.active?,
      usual_preferred_time: customer.usual_preferred_time&.strftime("%H:%M"),
      usual_window_start: customer.usual_window_start&.strftime("%H:%M"), usual_window_end: customer.usual_window_end&.strftime("%H:%M") }
  end

  def stop_params
    params.expect(quick_stop: [ :customer_id, :scheduled_date, :operation_kind, :package_count, :recurring, :starts_on, :ends_on,
      :source, :existing_order_id, :existing_schedule_id, :existing_revision, :existing_items_revision, :clear_merchandise_confirmed,
      :time_preference, :preferred_time, :window_start, :window_end, :notes, :destination, :run_revision,
      { weekdays: [], removed_item_ids: [], customer: [ :name, :address, :city, :phone, :contact, :external_code, :notes, :latitude, :longitude, :location_confirmed ],
        items: [ [ :id, :product_id, :description, :unit, :quantity ] ] } ])
  end
end
