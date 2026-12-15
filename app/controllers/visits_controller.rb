class VisitsController < ManagementController
  before_action :set_run
  before_action :set_visit, only: [ :edit, :update ]
  before_action :load_options, unless: -> { request.format.json? }

  def new
    @visit = @delivery_run.visits.new(company: Current.company, position: @delivery_run.visits.maximum(:position).to_i + 1)
    @visit.delivery_items.build
  end

  def create
    @visit = @delivery_run.visits.new(visit_params.except(:customer_id).merge(company: Current.company))
    @visit.customer = Current.company.customers.find(visit_params[:customer_id]) if visit_params[:customer_id].present?
    @visit.confirmed_by = Current.user unless @visit.pending?
    @visit.assign_attributes(recorded_at: Time.current, recorded_at_source: "server") if @visit.receipt_version == 1 && !@visit.pending? && @visit.recorded_at.nil?
    unless @delivery_run.editable?
      @visit.errors.add(:base, "La hoja ya no admite paradas manuales")
      return render :new, status: :unprocessable_entity
    end
    saved = Current.company.with_lock do
      @delivery_run.reload
      if params[:run_revision] != @delivery_run.updated_at.iso8601(6)
        @visit.errors.add(:base, "La hoja cambió; actualizá antes de agregar la parada")
        false
      else
        @visit.position = @delivery_run.visits.maximum(:position).to_i + 1 if visit_params[:position].blank?
        @delivery_run.editable? && @visit.save.tap { |success| @delivery_run.touch if success }
      end
    end
    if saved
      redirect_to delivery_run_path(@delivery_run), notice: "Visita agregada correctamente.", status: :see_other
    else
      render :new, status: :unprocessable_entity
    end
  end

  def edit
    return unless request.format.json?

    render json: {
      id: @visit.id, customer_name: @visit.customer_name, status: @visit.status,
      items: @visit.delivery_items.order(:id).map do |item|
        { id: item.id, description: item.description, planned_quantity: item.planned_quantity.to_s,
          delivered_quantity: item.delivered_quantity&.to_s, unit: item.unit }
      end
    }
  end

  def update
    saved = Current.company.with_lock do
      @delivery_run.reload
      @visit.with_lock do
        @visit.assign_attributes(execution_params)
        @visit.confirmed_by = Current.user if @visit.status_in_database == "pending" && !@visit.pending?
        @visit.assign_attributes(recorded_at: Time.current, recorded_at_source: "server") if @visit.receipt_version == 1 && !@visit.pending? && @visit.recorded_at.nil?
        saved_visit = if @visit.will_save_change_to_position? && params[:run_revision] != @delivery_run.updated_at.iso8601(6)
          @visit.errors.add(:position, "la hoja cambió; actualizá antes de reordenar")
          false
        else
          @visit.save
        end
        saved_visit.tap do |success|
          @delivery_run.touch if success && @visit.saved_change_to_position?
          if success && !@visit.pending? && (@delivery_run.assigned? || @delivery_run.in_progress?)
            @delivery_run.update!(status: @delivery_run.visits.pending.exists? ? :in_progress : :completed)
          end
        end
      end
    end
    if saved
      respond_to do |format|
        format.html { redirect_to delivery_run_path(@delivery_run), notice: "Visita y cantidades guardadas correctamente.", status: :see_other }
        format.json { render json: { id: @visit.id, status: @visit.status, recorded_at: @visit.recorded_at } }
      end
    else
      respond_to do |format|
        format.html { render :edit, status: :unprocessable_entity }
        format.json { render json: { errors: @visit.errors.full_messages }, status: :unprocessable_entity }
      end
    end
  end

  private

  def set_run
    @delivery_run = Current.company.delivery_runs.find(params[:delivery_run_id])
  end

  def set_visit
    @visit = @delivery_run.visits.find(params[:id])
  end

  def load_options
    @customers = Current.company.customers.alphabetical
    existing_ids = @visit&.delivery_items&.pluck(:product_id) || []
    @products = Current.company.products.active.or(Current.company.products.where(id: existing_ids)).alphabetical
  end

  def execution_params
    attributes = visit_params.except(:customer_id)
    return attributes if @visit.delivery_orders.empty?
    # Order-backed merchandise is edited through its order; execution may only
    # record quantities and notes for existing items.
    nested = attributes[:delivery_items_attributes]
    rows = nested.is_a?(Array) ? nested : nested&.values
    if rows
      attributes[:delivery_items_attributes] = rows.map do |row|
        raise ActiveRecord::RecordNotFound unless @visit.delivery_items.exists?(id: row[:id])
        row.slice(:id, :delivered_quantity, :notes)
      end
    end
    attributes
  end

  def visit_params
    params.expect(visit: [ :customer_id, :position, :status, :notes, :failure_reason, :receipt_version,
      delivery_items_attributes: [ [ :id, :product_id, :description, :unit, :planned_quantity, :delivered_quantity, :notes, :_destroy ] ] ])
  end
end
