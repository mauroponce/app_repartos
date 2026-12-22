module Water
  class AdjustBalance
    class InvalidAdjustment < StandardError; end

    def initialize(customer:, size_liters:, new_balance:, actor:, reason:, kind: "balance_correction")
      @customer = customer
      @size_liters = size_liters.to_i
      @new_balance = Integer(new_balance.to_s, 10)
      @actor = actor
      @reason = reason.to_s.strip
      @kind = kind
    rescue ArgumentError
      raise InvalidAdjustment, "Indicá un saldo entero válido."
    end

    def call
      raise InvalidAdjustment, "El saldo no puede ser negativo." if @new_balance.negative?
      raise InvalidAdjustment, "La cantidad de envases es demasiado grande." if @new_balance > 2_147_483_647
      raise InvalidAdjustment, "Indicá un motivo de al menos 10 caracteres." if @kind == "balance_correction" && @reason.length < 10
      raise InvalidAdjustment, "Tamaño de bidón inválido." unless [ 12, 20 ].include?(@size_liters)
      raise InvalidAdjustment, "Usuario ajeno a la empresa." if @actor && @actor.company_id != @customer.company_id

      @customer.with_lock do
        field = "water_balance_#{@size_liters}l"
        before = @customer.public_send(field)
        if before == @new_balance
          @customer.update!("water_balance_#{@size_liters}l_known" => true) if @customer.company.water_delivery? && !@customer.public_send("water_balance_#{@size_liters}l_known?")
          return
        end

        attributes = { field => @new_balance }
        attributes["water_balance_#{@size_liters}l_known"] = true if @customer.company.water_delivery?
        @customer.update!(attributes)
        @customer.company.water_container_movements.create!(
          customer: @customer, actor: @actor, size_liters: @size_liters,
          kind: @kind, delta: @new_balance - before, balance_before: before,
          balance_after: @new_balance, reason: @reason.presence
        )
      end
    end
  end
end
