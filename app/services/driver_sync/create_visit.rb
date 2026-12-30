module DriverSync
  class CreateVisit
    class InvalidVisit < StandardError; end

    def initialize(company:, user:, sync_operation:, payload:)
      @company, @user, @sync_operation, @payload = company, user, sync_operation, payload
    end

    def call
      unless @company.water_delivery? && @company.driver_customer_creation_enabled? && @user.driver? && @user.active?
        raise InvalidVisit, "Agregar visitas desde el reparto no está habilitado."
      end
      date = Date.iso8601(@payload.fetch("scheduled_date").to_s)
      recorded_at = @sync_operation.client_recorded_at || Time.current
      recorded_date = recorded_at.in_time_zone(@company.time_zone).to_date
      today = Time.current.in_time_zone(@company.time_zone).to_date
      unless date == recorded_date && recorded_date.between?(today - 30.days, today) && recorded_at <= Time.current + 5.minutes
        raise InvalidVisit, "La visita debe corresponder a la jornada en que la registraste."
      end

      @company.lock!("FOR NO KEY UPDATE")
      route = @company.delivery_routes.find_by(id: @payload["delivery_route_id"], driver_id: @user.id,
        scheduled_date: date, status: %w[published in_progress])
      raise InvalidVisit, "El recorrido ya no está disponible. Pedí revisión a administración." unless route
      route.lock!
      customer = DriverSync.resolve_customer(company: @company, user: @user, payload: @payload)
      raise InvalidVisit, "El cliente no está disponible." unless customer&.active?
      customer.lock!
      if @company.stops.where(customer_id: customer.id, scheduled_date: date).where.not(status: "skipped").exists?
        raise InvalidVisit, "Este cliente ya tiene una visita para la jornada. Usá esa visita."
      end

      stop = @company.stops.create!(company: @company, customer: customer, delivery_route: route,
        scheduled_date: date, status: "pending", position: (route.stops.maximum(:position) || 0) + 1,
        creation_key: @sync_operation.operation_id, assignment_locked: true,
        water_unit_price_20l: @company.water_catalog_only? ? nil : @company.water_price_20l,
        water_unit_price_12l: @company.water_catalog_only? ? nil : @company.water_price_12l)
      @sync_operation.stop = stop
      @sync_operation.customer = customer
      @sync_operation.delivery_route = route
      @sync_operation.status = "applied"
    rescue KeyError, ArgumentError
      raise InvalidVisit, "Revisá la fecha y el recorrido de la visita."
    end
  end
end
