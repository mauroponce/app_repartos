module Planning
  class SyncCustomerToday
    def initialize(customer:)
      @customer = customer
      @company = customer.company
    end

    def call
      return unless @customer.active?

      date = Time.current.in_time_zone(@company.time_zone).to_date
      schedules = @customer.customer_schedules.active.for_weekday(date.cwday).select { |schedule| schedule.occurs_on?(date) }
      return if schedules.empty?

      MaterializeDayStops.new(company: @company, scheduled_date: date, schedule_ids: schedules.map(&:id)).call
      stops = @company.stops.for_date(date).unassigned.where(customer_id: @customer.id).to_a
      Routing::ClusterPlanner.new(company: @company, scheduled_date: date, stops: stops,
        assign_floating: !@company.water_delivery?).call if stops.any?
      RefreshRoutes.call(routes: @company.delivery_routes.for_date(date).where(status: "draft").to_a)
    end
  end
end
