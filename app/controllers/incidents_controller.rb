class IncidentsController < WorkflowManagementController
  layout "admin_v2"
  before_action :workflow_options

  def index
    @v2_page = :issues
    relation = Current.company.incidents.includes(:driver, :customer, :assigned_to, delivery_run: :vehicle)
    %w[kind priority status driver_id delivery_run_id customer_id assigned_to_id].each do |field|
      relation = relation.where(field => params[field]) if params[field].present? && params[field] != "overdue"
    end
    relation = relation.unresolved.where("due_at < ?", Time.current) if params[:status] == "overdue"
    relation = relation.where("COALESCE(incidents.occurred_at, incidents.created_at) >= ?", Date.iso8601(params[:start_on]).in_time_zone.beginning_of_day) if params[:start_on].present?
    relation = relation.where("COALESCE(incidents.occurred_at, incidents.created_at) < ?", (Date.iso8601(params[:end_on]) + 1).in_time_zone.beginning_of_day) if params[:end_on].present?
    if params[:priority_filter].present?
      relation = params[:priority_filter] == "automatic" ? relation.where(outcome: "automatic") : relation.where(priority: params[:priority_filter])
    end
    if params[:q].present?
      query = "%#{ActiveRecord::Base.sanitize_sql_like(params[:q].strip)}%"
      relation = relation.left_joins(:customer).where("incidents.cause_name ILIKE :q OR customers.name ILIKE :q OR CAST(incidents.id AS TEXT) ILIKE :q", q: query)
    end
    @filtered_counts = relation.group(:status).count
    visible = case params[:tab]
    when "pending" then relation.where(status: %w[open needs_decision])
    when "working" then relation.where(status: "follow_up")
    when "resolved" then relation.where(status: "resolved")
    when "dismissed" then relation.where(status: "dismissed")
    else relation
    end
    @visible_incidents = visible.order(Arel.sql("CASE WHEN incidents.status IN ('open','needs_decision','follow_up') AND incidents.priority = 'urgent' THEN 0 WHEN incidents.status IN ('open','needs_decision') THEN 1 WHEN incidents.status = 'follow_up' THEN 2 ELSE 3 END, incidents.created_at DESC, incidents.id DESC")).limit(200).to_a
  end

  def show
    @v2_page = :issues
    @incident = Current.company.incidents.includes(:reporter, :driver, :assigned_to, :customer, delivery_run: :vehicle, incident_photos: { file_attachment: :blob }).find(params[:id])
    @events = @incident.workflow_events.includes(:user).order(:id)
    @tasks = @incident.workflow_tasks.includes(:assignee, :customer).order(:id)
    render partial: "panel", locals: { incident: @incident, events: @events }, layout: false if params[:panel] == "1"
  end

  def new
    @v2_page = :issues
    IncidentCause.ensure_defaults!(Current.company)
    @causes = Current.company.incident_causes.active.ordered.to_a
    @report_date = params[:date].present? ? Date.iso8601(params[:date]) : Current.company.local_date
    @published_runs = Current.company.delivery_runs.published_to_driver.where(scheduled_date: @report_date,
      status: %w[assigned in_progress]).includes(:driver, visits: [ :customer, :delivery_items ]).order(:id).limit(40).to_a
    @selected_run = @published_runs.find { |run| run.id.to_s == params[:delivery_run_id].to_s } || @published_runs.first
    @selected_visit = @selected_run&.visits&.find { |visit| visit.id.to_s == params[:visit_id].to_s }
    render partial: "manual_form", layout: false
  end

  def create
    values = params.expect(report: %i[delivery_run_id visit_id cause_id outcome description urgent vehicle_blocked pending_packages items_json]).to_h
    values["items"] = JSON.parse(values.delete("items_json").presence || "[]")
    result = IncidentRecorder.report_manual_v4(user: Current.user, operation_id: params[:operation_id],
      attributes: values, photos: Array(params[:photos]))
    return render json: result, status: :created if request.xhr? || request.format.json?
    redirect_to incident_path(result.fetch("incident_id")), notice: "Incidencia registrada.", status: :see_other
  end

  rescue_from JSON::ParserError, with: -> { invalid_workflow(ArgumentError.new("Revisá las cantidades informadas")) }

  def act
    result = workflow_actions.incident_action(id: params[:id], operation_id: params[:operation_id], attributes: params.expect(decision: [ :action, :message, :version, :responsible_id, :assignee_id, :date, :due_at ]).to_h)
    return render json: result if request.xhr? || request.format.json?
    redirect_to incident_path(result.fetch("incident_id")), notice: "Decisión registrada y aviso interno generado.", status: :see_other
  end

  def publish_retry
    result = IncidentRetryPublisher.call(user: Current.user, incident_id: params[:id], operation_id: params[:operation_id], attributes: params.expect(retry: %i[version date departure driver_id vehicle_id pending_packages]).to_h)
    return render json: result if request.xhr? || request.format.json?
    redirect_to incident_path(result.fetch(:incident_id)), notice: "Reintento publicado.", status: :see_other
  end

  def retry_preview
    result = IncidentRetryPublisher.preview(user: Current.user, incident_id: params[:id],
      attributes: params.expect(retry: %i[version date departure driver_id vehicle_id pending_packages]).to_h)
    render json: result
  end

  private

  def invalid_workflow(error)
    return render json: { error: error.message }, status: :conflict if request.xhr? || request.format.json?
    super
  end
end
