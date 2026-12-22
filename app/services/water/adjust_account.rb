module Water
  class AdjustAccount
    class InvalidAdjustment < StandardError; end

    def initialize(customer:, actor:, amount:, direction:, reason:, office_request_id:)
      @customer, @actor, @amount = customer, actor, amount
      @direction, @reason, @office_request_id = direction, reason.to_s.strip, office_request_id.to_s
    end

    def call
      unless @customer.company.water_delivery? && @actor.admin? && @actor.company_id == @customer.company_id
        raise InvalidAdjustment, "Sólo administración de esta empresa puede ajustar la cuenta."
      end
      raise InvalidAdjustment, "Elegí débito o crédito." unless %w[debit credit].include?(@direction)
      raise InvalidAdjustment, "Indicá un motivo de al menos 10 caracteres." if @reason.length < 10
      unless @office_request_id.match?(/\A[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\z/i)
        raise InvalidAdjustment, "Falta la clave del ajuste; recargá el formulario."
      end
      amount = BigDecimal(@amount.to_s)
      raise InvalidAdjustment, "Ingresá un importe positivo con hasta dos decimales." unless amount.positive? && amount.round(2) == amount
      signed = @direction == "debit" ? amount : -amount

      @customer.with_lock do
        if (existing = WaterAccountEntry.find_by(office_request_id: @office_request_id))
          if existing.company_id != @customer.company_id || existing.customer_id != @customer.id ||
              existing.actor_id != @actor.id || existing.amount != signed || existing.reason != @reason
            raise InvalidAdjustment, "La clave del ajuste ya fue utilizada con otros datos."
          end
          return existing
        end
        @customer.water_account_entries.create!(company: @customer.company, actor: @actor,
          kind: "adjustment", amount: signed, reason: @reason,
          office_request_id: @office_request_id)
      end
    rescue ArgumentError
      raise InvalidAdjustment, "Ingresá un importe válido."
    end
  end
end
