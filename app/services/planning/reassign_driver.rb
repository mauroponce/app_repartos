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
      @route
    end
  end
end
