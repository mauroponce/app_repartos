module Planning
  class ReassignDriver
    def initialize(delivery_route:, new_driver:, new_vehicle: :keep)
      @route = delivery_route
      @new_driver = new_driver
      @new_vehicle = new_vehicle
    end

    def call
      attrs = { driver: @new_driver }
      if @new_vehicle == :keep
        attrs[:vehicle] = @new_driver&.usual_vehicle if @route.company.use_vehicles? && @route.vehicle.nil? && @new_driver&.usual_vehicle&.status == "active"
      else
        attrs[:vehicle] = @new_vehicle
      end

      @route.update!(attrs)
      if @new_driver.present?
        Planning::ConsolidateDriverRoutes.new(company: @route.company, scheduled_date: @route.scheduled_date).call
        return @route.company.delivery_routes.find_by(id: @route.id) ||
               @route.company.delivery_routes.for_date(@route.scheduled_date).where(driver_id: @new_driver.id).active.first
      end
      @route
    end
  end
end
