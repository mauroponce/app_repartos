module DriverSync
  class CreateSchedule
    class InvalidSchedule < StandardError; end

    def initialize(company:, user:, sync_operation:, payload:)
      @company, @user, @sync_operation, @payload = company, user, sync_operation, payload
    end

    def call
      unless @company.water_delivery? && @company.driver_customer_recurrence_enabled? && @user.driver? && @user.active?
        raise InvalidSchedule, "Las visitas recurrentes no están habilitadas para este repartidor."
      end
      customer = DriverSync.resolve_customer(company: @company, user: @user, payload: @payload)
      raise InvalidSchedule, "El cliente no está disponible." unless customer&.active?
      weekday = Integer(@payload.fetch("weekday"))
      interval = Integer(@payload.fetch("interval_weeks"))
      starts_on = Date.iso8601(@payload.fetch("starts_on").to_s)
      raise InvalidSchedule, "Ese día ya tiene una visita recurrente." if customer.customer_schedules.active.exists?(weekday: weekday)
      usual_driver = if @payload["usual_driver_id"].present?
        @company.active_drivers.find_by(id: @payload["usual_driver_id"])
      else
        @user
      end
      raise InvalidSchedule, "Elegí un repartidor activo de la empresa." unless usual_driver
      customer.customer_schedules.create!(company: @company, weekday: weekday, interval_weeks: interval,
        starts_on: starts_on, usual_driver: usual_driver)
      @sync_operation.customer = customer
      @sync_operation.status = "applied"
    rescue KeyError, ArgumentError, TypeError
      raise InvalidSchedule, "Revisá el día y la frecuencia de la visita."
    end
  end
end
