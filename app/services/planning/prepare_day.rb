module Planning
  class PrepareDay
    def initialize(company:, scheduled_date:)
      @company = company
      @date = scheduled_date
    end

    def call
      today = Time.current.in_time_zone(@company.time_zone).to_date
      return if @date < today || @date > today + 1.day

      @company.with_lock("FOR NO KEY UPDATE") do
        MaterializeDayStops.new(company: @company, scheduled_date: @date).call
        Routing::ClusterPlanner.new(company: @company, scheduled_date: @date,
          assign_floating: !@company.water_delivery?).call
        publish_ready_routes
      end
    end

    private

    def publish_ready_routes
      routes = @company.delivery_routes.for_date(@date).where(status: "draft").includes(:stops).to_a
      Planning::PublicationReadiness.new(routes).errors_by_route.each do |route, errors|
        next if errors.any?

        route.make_available!
      end
    end
  end
end
