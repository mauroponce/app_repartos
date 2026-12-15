class IncidentCausesController < WorkflowManagementController
  layout "admin_v2"
  before_action :load_defaults

  def index
    @v2_page = :causes
    @causes = Current.company.incident_causes.ordered.to_a
  end

  def create
    cause = nil
    Current.company.with_lock do
      values = cause_params
      position = Current.company.incident_causes.where(group: values[:group]).maximum(:position).to_i + 1
      cause = Current.company.incident_causes.create!(values.merge(position: position))
    end
    render json: { id: cause.id, message: "Causa guardada." }, status: :created
  rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotUnique => error
    render json: { error: error.message }, status: :unprocessable_entity
  end

  def update
    cause = Current.company.incident_causes.find(params[:id])
    Current.company.with_lock do
      cause.reload
      raise WorkflowCommands::Conflict, "La causa cambió; actualizá el formulario" unless cause.lock_version.to_s == params[:incident_cause][:lock_version].to_s
      values = cause_params
      if values[:group] != cause.group
        raise ArgumentError, "El grupo de una causa existente se conserva; creá una nueva causa en el otro grupo"
      end
      cause.update!(values)
    end
    render json: { id: cause.id, message: "Causa guardada." }
  rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotUnique, ArgumentError, WorkflowCommands::Conflict => error
    render json: { error: error.message }, status: :conflict
  end

  def move
    cause = IncidentCause.move!(user: Current.user, id: params[:id], direction: params[:direction], version: params[:version])
    render json: { id: cause.id, message: "Orden actualizado." }
  rescue WorkflowCommands::Conflict, ActiveRecord::RecordInvalid => error
    render json: { error: error.message }, status: :conflict
  end

  private

  def load_defaults
    IncidentCause.ensure_defaults!(Current.company)
  end

  def cause_params
    params.expect(incident_cause: %i[name group priority comment_required active]).to_h.symbolize_keys
  end
end
