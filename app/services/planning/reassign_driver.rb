module Planning
  class ReassignDriver
    def initialize(delivery_route:, new_driver:, new_vehicle: :keep, actor: nil)
      @route = delivery_route
      @new_driver = new_driver
      @new_vehicle = new_vehicle
      @actor = actor
    end

    def call
      return reassign unless @route.company.water_delivery?

      @route.company.with_lock do
        stop_ids = @route.stops.order(:id).pluck(:id)
        @route.stops.where(id: stop_ids).order(:id).each(&:lock!)
        @route.lock!
        unless @route.editable? && @route.stops.order(:id).pluck(:id) == stop_ids
          raise ArgumentError, "La ruta cambió; actualizá la planificación antes de reasignarla."
        end
        if @new_driver && (!@new_driver.active? || !@new_driver.driver? || @new_driver.company_id != @route.company_id)
          raise ArgumentError, "El reemplazo debe ser un repartidor activo de la misma empresa."
        end
        if @new_driver&.id != @route.driver_id
          if @route.stops.reload.any?(&:closed?)
            raise ArgumentError, "No se puede cambiar el repartidor de una ruta con visitas cerradas."
          end
        end
        if @new_driver && @new_driver.id != @route.driver_id
          others = @route.company.delivery_routes.for_date(@route.scheduled_date).active.where(driver_id: @new_driver.id).where.not(id: @route.id).includes(:stops)
          if others.any? { |route| !route.editable? || route.stops.any?(&:closed?) }
            raise ArgumentError, "El repartidor ya tiene una ruta en curso, finalizada o con visitas cerradas."
          end
        end
        reassign
      end
    end

    private

    def reassign
      old_driver_id = @route.driver_id
      old_driver_name = @route.driver&.name || "Sin repartidor"
      old_vehicle_id = @route.vehicle_id
      old_vehicle_name = @route.vehicle&.display_name || "Sin vehículo"

      attrs = { driver: @new_driver }
      if @new_vehicle == :keep
        attrs[:vehicle] = @new_driver&.usual_vehicle if @route.company.use_vehicles? && @route.vehicle.nil? && @new_driver&.usual_vehicle&.status == "active"
      else
        attrs[:vehicle] = @new_vehicle
      end

      @route.update!(attrs)
      final_route = @route
      if @new_driver.present?
        Planning::ConsolidateDriverRoutes.new(company: @route.company, scheduled_date: @route.scheduled_date, driver: @new_driver).call
        final_route = @route.company.delivery_routes.find_by(id: @route.id) ||
                      @route.company.delivery_routes.for_date(@route.scheduled_date).where(driver_id: @new_driver.id).active.first
      end

      if final_route.present?
        if old_driver_id != final_route.driver_id
          final_route.record_event!(
            kind: "driver_changed",
            description: "Repartidor cambiado de #{old_driver_name} a #{final_route.driver&.name || 'Sin repartidor'}",
            actor: @actor,
            metadata: { previous_driver_name: old_driver_name, new_driver_name: final_route.driver&.name }
          )
        end
        if old_vehicle_id != final_route.vehicle_id
          final_route.record_event!(
            kind: "vehicle_changed",
            description: "Vehículo cambiado de #{old_vehicle_name} a #{final_route.vehicle&.display_name || 'Sin vehículo'}",
            actor: @actor,
            metadata: { previous_vehicle_label: old_vehicle_name, new_vehicle_label: final_route.vehicle&.display_name }
          )
        end
      end

      final_route
    end
  end
end
