module DriverSync
  class CollectPayment
    class InvalidCollection < StandardError; end

    def initialize(company:, user:, sync_operation:, payload:)
      @company, @user, @sync_operation, @payload = company, user, sync_operation, payload
    end

    def call
      unless @company.water_delivery? && @company.driver_independent_collections_enabled? && @user.driver? && @user.active?
        raise InvalidCollection, "La cobranza independiente no está habilitada para este repartidor."
      end

      route = @company.delivery_routes.find_by(id: @payload["delivery_route_id"], driver_id: @user.id,
        status: %w[published in_progress completed])
      raise InvalidCollection, "Elegí una ruta asignada de la jornada." unless route
      route.lock!
      unless route.driver_id == @user.id && %w[published in_progress completed].include?(route.status)
        raise InvalidCollection, "La ruta ya no está asignada o disponible."
      end
      raise InvalidCollection, "La ruta ya fue rendida; pedí ayuda a administración." if route.route_reconciliation.present?
      today = Time.current.in_time_zone(@company.time_zone).to_date
      if route.scheduled_date > today || @payload["scheduled_date"].to_s != route.scheduled_date.iso8601
        raise InvalidCollection, "La fecha del cobro no coincide con la jornada de la ruta."
      end

      customer = DriverSync.resolve_customer(company: @company, user: @user, payload: @payload)
      raise InvalidCollection, "El cliente no está disponible para este repartidor." unless customer
      raise InvalidCollection, "El saldo del cliente no está confirmado." unless customer.water_account_opening_known?
      cash = amount(@payload.dig("payments", "cash"))
      transfer = amount(@payload.dig("payments", "transfer"))
      total = cash + transfer
      raise InvalidCollection, "Ingresá un importe a cobrar." unless total.positive?

      customer.with_lock do
        unless customer.active? && customer.water_account_opening_known?
          raise InvalidCollection, "El cliente o su saldo ya no está disponible para cobrar."
        end
        available = [ customer.water_projected_balance, 0.to_d ].max
        if total > available
          raise InvalidCollection, "El saldo cambió o el cobro supera la deuda disponible. Actualizá la cuenta antes de reintentar."
        end
        @sync_operation.delivery_route = route
        @sync_operation.status = "applied"
        @sync_operation.save!
        { "cash" => cash, "transfer" => transfer }.each do |method, value|
          next unless value.positive?

          Water::RecordPayment.new(customer: customer, amount: value, method: method,
            actor: @user, source: "driver", delivery_route: route, sync_operation: @sync_operation,
            reference: @payload["reference"].to_s.strip.presence).call
        end
        if route.status == "published"
          route.update!(status: "in_progress", started_at: @sync_operation.client_recorded_at || Time.current)
          route.record_event!(kind: "started", description: "Recorrido iniciado por #{@user.name}",
            actor: @user, occurred_at: route.started_at)
        end
      end
    rescue ArgumentError, TypeError
      raise InvalidCollection, "Ingresá importes válidos con hasta dos decimales."
    end

    private

    def amount(raw)
      value = BigDecimal((raw.presence || "0").to_s)
      raise InvalidCollection, "Ingresá importes positivos con hasta dos decimales." unless value.finite? &&
        value >= 0 && value.round(2) == value && value < 1_000_000_000
      value
    end
  end
end
