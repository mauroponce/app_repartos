class OperationDirectoriesController < ManagementController
  def drivers
    @drivers = paginate(Current.company.driver_profiles.order(:name))
  end

  def schedules
    relation = Current.company.delivery_schedules.joins(:customer).includes(:customer, :driver_profile)
    if params[:q].present?
      query = "%#{Customer.sanitize_sql_like(params[:q].to_s.strip.first(120))}%"
      relation = relation.where("customers.name ILIKE ? OR customers.city ILIKE ?", query, query)
    end
    relation = relation.where(weekday: params[:weekday]) if params[:weekday].to_s.in?((1..7).map(&:to_s))
    relation = case params[:status]
    when "active" then relation.active
    when "paused" then relation.where(active: false, finished_at: nil, retired: false)
    when "finished" then relation.where.not(finished_at: nil)
    else relation
    end
    @schedules = paginate(relation.order(:weekday, :visit_order, :id))
    @item_counts = Current.company.delivery_schedule_items.where(delivery_schedule_id: @schedules.map(&:id)).group(:delivery_schedule_id).count
  end

  def locations
    @customers = paginate(Current.company.customers.order(:name))
  end
end
