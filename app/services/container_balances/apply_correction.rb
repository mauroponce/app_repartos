module ContainerBalances
  class ApplyCorrection
    class InvalidCorrection < StandardError; end

    def self.call(stop:, actor:, deltas:, reason:, correction: nil)
      unless stop.company.water_delivery? && actor&.admin? && actor.company_id == stop.company_id
        raise InvalidCorrection, "Sólo administración de esta empresa puede corregir envases."
      end
      raise InvalidCorrection, "Indicá un motivo de al menos 10 caracteres." if reason.to_s.strip.length < 10
      stop.customer.with_lock do
        deltas.each do |type_id, raw_delta|
          delta = Integer(raw_delta.to_s, 10)
          next if delta.zero?
          raise InvalidCorrection, "La diferencia de envases es demasiado grande." unless delta.between?(-2_147_483_648, 2_147_483_647)
          type = stop.company.returnable_container_types.find(type_id)
          balance = stop.customer.customer_container_balances.find_by(returnable_container_type_id: type.id)
          unless balance
            balance = stop.customer.customer_container_balances.new(company: stop.company,
              returnable_container_type: type, quantity: 0, opening_known: false)
            balance.ledger_write = true
            balance.save!
          end
          before = balance.quantity
          after = before + delta
          pending = ContainerBalances::Reconciliation.pending?(balance: balance, stop: stop)
          raise InvalidCorrection, "La cantidad de envases es demasiado grande." unless after.between?(-2_147_483_647, 2_147_483_647)
          balance.ledger_write = true
          balance.update!(quantity: pending ? before : after,
            needs_review: pending || balance.needs_review? || (balance.opening_known? && after.negative?))
          stop.company.water_container_movements.create!(customer: stop.customer, stop: stop, actor: actor,
            water_closure_correction: correction, returnable_container_type: type,
            size_liters: type.historical_key&.delete_prefix("water_")&.delete_suffix("l")&.to_i,
            kind: "correction", delta: delta, balance_before: before, balance_after: after,
            applied_to_balance: !pending, reason: reason)
        end
      end
    rescue ArgumentError, TypeError
      raise InvalidCorrection, "Indicá cantidades enteras de envases."
    end
  end
end
