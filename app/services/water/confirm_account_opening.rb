module Water
  class ConfirmAccountOpening
    class InvalidOpening < StandardError; end

    def initialize(customer:, actor:, amount:, direction:, office_request_id:)
      @customer, @actor, @amount, @direction, @office_request_id = customer, actor, amount, direction, office_request_id
    end

    def call
      unless @customer.company.water_delivery? && @actor&.admin? && @actor.company_id == @customer.company_id
        raise InvalidOpening, "Sólo administración de esta empresa puede confirmar la cuenta."
      end
      raise InvalidOpening, "La apertura ya está confirmada." if @customer.water_account_opening_known?
      raise InvalidOpening, "Elegí el estado de la cuenta." unless %w[none debt credit].include?(@direction)
      amount = if @direction == "none"
        0.to_d
      else
        values, error = Imports::WaterOpeningAmounts.parse({ water_opening_debt: (@amount if @direction == "debt"),
          water_opening_credit: (@amount if @direction == "credit") }, enabled: true)
        raise InvalidOpening, error if error
        value = values["water_opening_#{@direction}".to_sym]
        raise InvalidOpening, "Ingresá un importe mayor a cero y menor a 10.000.000.000." unless value&.between?(0.01, 9_999_999_999.99)
        @direction == "debt" ? value : -value
      end

      @customer.with_lock do
        raise InvalidOpening, "La apertura ya está confirmada." if @customer.water_account_opening_known?
        difference = amount - @customer.water_account_balance
        unless difference.zero?
          Water::AdjustAccount.new(customer: @customer, actor: @actor,
            amount: difference.abs, direction: difference.positive? ? "debit" : "credit",
            reason: "Confirmación del saldo previo del cliente", office_request_id: @office_request_id).call
        end
        @customer.update!(water_account_opening_known: true)
      end
    end
  end
end
