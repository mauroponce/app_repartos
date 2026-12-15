class AdminOverviewController < ManagementController
  layout "admin_v2"
  before_action :load_date
  before_action :load_resources

  def agenda
    @v2_page = :agenda
    render :overview
  end

  def assignments
    @v2_page = :assign
    render :overview
  end

  def weekly_routes
    @v2_page = :weekly
    @templates = Current.company.weekly_route_templates.includes(:driver, :vehicle, :weekly_route_members).order(:weekday, :name)
    render :overview
  end

  def sheets
    @v2_page = :sheets
    render :overview
  end

  def daily_report
    @v2_page = :report
    @completed_count = Current.company.visits.joins(:delivery_run)
      .where(delivery_runs: { scheduled_date: @date, status: %w[assigned in_progress completed] }, status: "completed").count
    render :overview
  end

  def fleet_usage
    @v2_page = :usage
    render :overview
  end

  private

  def load_resources
    @projection = PlanningOccurrences.new(company: Current.company, from: @date, to: @date)
    @drivers = Current.company.users.driver.index_by(&:id)
    @vehicles = Current.company.vehicles.includes(:usual_drivers).order(:id).to_a
    @unavailable_vehicle_ids = Current.company.vehicle_unavailabilities.where(on_date: @date).pluck(:vehicle_id).to_set
    @routes_by_vehicle = @projection.routes.group_by(&:vehicle_id)
  end

  def load_date
    @date = params[:date].present? ? Date.iso8601(params[:date]) : Current.company.local_date
  rescue Date::Error
    raise ActionController::BadRequest, "Fecha inválida"
  end
end
