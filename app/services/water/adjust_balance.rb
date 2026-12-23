module Water
  class AdjustBalance
    class InvalidAdjustment < StandardError; end

    def initialize(customer:, new_balance:, actor:, reason:, size_liters: nil, container_type: nil, kind: "balance_correction")
      @customer, @actor, @kind = customer, actor, kind
      @type = container_type
      @size_liters = size_liters.to_i if size_liters.present?
      @new_balance = Integer(new_balance.to_s, 10)
      @reason = reason.to_s.strip
    rescue ArgumentError
      raise InvalidAdjustment, "Indicá un saldo entero válido."
    end

    def call
      raise InvalidAdjustment, "El saldo no puede ser negativo." if @new_balance.negative?
      raise InvalidAdjustment, "La cantidad de envases es demasiado grande." if @new_balance > 2_147_483_647
      raise InvalidAdjustment, "Indicá un motivo de al menos 10 caracteres." if @kind == "balance_correction" && @reason.length < 10
      raise InvalidAdjustment, "Usuario ajeno a la empresa." if @actor && @actor.company_id != @customer.company_id
      raise InvalidAdjustment, "Sólo administración puede ajustar envases." if @actor&.driver?
      raise InvalidAdjustment, "Sólo administración puede corregir envases." if @kind == "balance_correction" && !@actor&.admin?
      raise InvalidAdjustment, "Tipo de envase ajeno a la empresa." if @type && (@type.company_id != @customer.company_id || !@customer.company.water_delivery?)
      @size_liters ||= @type.historical_key.delete_prefix("water_").delete_suffix("l").to_i if @type&.historical_key.present?
      raise InvalidAdjustment, "Tamaño de bidón inválido." unless @type || [ 12, 20 ].include?(@size_liters)
      raise InvalidAdjustment, "El formato no coincide con el envase." if @type && @size_liters && @type.historical_key != "water_#{@size_liters}l"

      @customer.with_lock do
        if @size_liters
          adjust_historical!
        else
          adjust_dynamic!
        end
      end
    end

    private

    def adjust_historical!
      field = "water_balance_#{@size_liters}l"
      before = @customer.public_send(field)
      if @customer.company.water_delivery?
        type = @customer.company.returnable_container_types.find_by!(historical_key: "water_#{@size_liters}l")
        projected = @customer.customer_container_balances.find_by(returnable_container_type: type)
        unless projected && [ projected.quantity, projected.opening_known ] == [ before, @customer.public_send("#{field}_known") ]
          raise InvalidAdjustment, "El saldo del envase no coincide con el saldo histórico; revisalo antes de corregir."
        end
      end
      if @kind == "initial" && @customer.water_container_movements.where(size_liters: @size_liters).exists?
        return if before == @new_balance && !@customer.water_container_movements.where(size_liters: @size_liters).where.not(kind: "initial").exists?
        raise InvalidAdjustment, "El saldo inicial ya tiene movimientos; usá una corrección."
      end
      if @kind == "initial" && before.positive? && before != @new_balance
        raise InvalidAdjustment, "El saldo inicial ya tiene un valor; usá una corrección."
      end
      if before == @new_balance
        @customer.update!("water_balance_#{@size_liters}l_known" => true) if @customer.company.water_delivery? && !@customer.public_send("water_balance_#{@size_liters}l_known?")
        return
      end
      attributes = { field => @new_balance }
      attributes["water_balance_#{@size_liters}l_known"] = true if @customer.company.water_delivery?
      @customer.update!(attributes)
      @customer.company.water_container_movements.create!(customer: @customer, actor: @actor, size_liters: @size_liters,
        kind: @kind, delta: @new_balance - before, balance_before: before, balance_after: @new_balance, reason: @reason.presence)
    end

    def adjust_dynamic!
      balance = @customer.customer_container_balances.find_or_initialize_by(company: @customer.company, returnable_container_type: @type)
      if @kind == "initial" && (balance.opening_known? || @customer.water_container_movements.exists?(returnable_container_type: @type))
        return if balance.opening_known? && balance.quantity == @new_balance && !@customer.water_container_movements.where(returnable_container_type: @type).where.not(kind: "initial").exists?
        raise InvalidAdjustment, "El saldo inicial ya fue registrado; usá una corrección."
      end
      before = balance.quantity
      was_known = balance.opening_known?
      balance.ledger_write = true
      balance.update!(quantity: @new_balance, opening_known: true)
      return if before == @new_balance && was_known

      @customer.company.water_container_movements.create!(customer: @customer, actor: @actor, returnable_container_type: @type,
        kind: @kind, delta: @new_balance - before, balance_before: before, balance_after: @new_balance, reason: @reason.presence)
    end
  end
end
