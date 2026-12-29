module ContainerBalances
  class SetBalance
    class InvalidBalance < StandardError; end

    def self.call(customer:, type:, quantity:, actor:, reason:, expected_movement_id: nil)
      unless customer.company.water_delivery? && type.company_id == customer.company_id &&
          actor&.admin? && actor.company_id == customer.company_id && actor.active?
        raise InvalidBalance, "Sólo administración de esta empresa puede ajustar envases."
      end
      value = Integer(quantity.to_s, 10)
      raise InvalidBalance, "Indicá una cantidad de envases válida." unless value.between?(0, 2_147_483_647)
      why = reason.to_s.strip
      raise InvalidBalance, "Indicá un motivo de al menos 10 caracteres." if why.length < 10

      customer.with_lock do
        latest_id = customer.water_container_movements.where(returnable_container_type_id: type.id).maximum(:id) || 0
        if !expected_movement_id.nil? && (!expected_movement_id.to_s.match?(/\A\d+\z/) || expected_movement_id.to_i != latest_id)
          raise InvalidBalance, "Los envases cambiaron desde que abriste el formulario. Actualizá la página y repetí el conteo."
        end
        balance = customer.customer_container_balances.find_by(returnable_container_type_id: type.id)
        unless balance
          balance = customer.customer_container_balances.new(company: customer.company, returnable_container_type: type,
            quantity: 0, opening_known: false)
          balance.ledger_write = true
          balance.save!
        end
        before = balance.quantity
        raise InvalidBalance, "El saldo ya está confirmado con esa cantidad." if balance.opening_known? && before == value && !balance.needs_review?
        raise InvalidBalance, "La diferencia de envases es demasiado grande." unless (value - before).between?(-2_147_483_648, 2_147_483_647)
        kind = balance.opening_known? || customer.water_container_movements.where(returnable_container_type_id: type.id).exists? ? "balance_correction" : "initial"
        balance.ledger_write = true
        balance.update!(quantity: value, opening_known: true, needs_review: false, historical_unverified: false)
        movement = customer.water_container_movements.create!(company: customer.company, returnable_container_type: type,
          size_liters: type.historical_key&.delete_prefix("water_")&.delete_suffix("l")&.to_i,
          actor: actor, kind: kind, delta: value - before, balance_before: before, balance_after: value,
          physical_count_reference_id: latest_id, reason: why)
        balance.ledger_write = true
        balance.update!(last_physical_count_movement_id: movement.id)
        balance
      end
    rescue ArgumentError, TypeError
      raise InvalidBalance, "Indicá una cantidad entera de envases."
    end
  end
end
