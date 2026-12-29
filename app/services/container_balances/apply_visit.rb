module ContainerBalances
  class ApplyVisit
    class InvalidVisit < StandardError; end

    def self.call(stop:, returns:, actor:, sync_operation: nil)
      company = stop.company
      unless company.water_delivery? && actor && actor.company_id == company.id &&
          (actor.admin? || (actor.driver? && stop.delivery_route&.driver_id == actor.id && sync_operation&.user_id == actor.id))
        raise InvalidVisit, "La visita no corresponde al usuario o a la empresa."
      end
      stop.customer.with_lock do
        lines = stop.stop_product_lines.where(operational: true).includes(:returnable_container_type, :product).to_a
        totals = ContainerBalances::VisitQuantities.call(company: company, lines: lines, returns: returns)
        totals.each do |type_id, values|
          delivered, returned = values.values_at(:delivered, :returned)
          next if delivered.zero? && returned.zero?

          type = company.returnable_container_types.find(type_id)
          balance = stop.customer.customer_container_balances.find_by(returnable_container_type_id: type_id)
          unless balance
            balance = stop.customer.customer_container_balances.new(company: company, returnable_container_type: type,
              quantity: 0, opening_known: false)
            balance.ledger_write = true
            balance.save!
          end
          before = balance.quantity
          after = before + delivered - returned
          delta = after - before
          pending = ContainerBalances::Reconciliation.pending?(balance: balance, stop: stop)
          unless after.between?(-2_147_483_647, 2_147_483_647) && delta.between?(-2_147_483_648, 2_147_483_647)
            raise InvalidVisit, "La cantidad de envases es demasiado grande."
          end

          balance.ledger_write = true
          balance.update!(quantity: pending ? before : after,
            needs_review: pending || balance.needs_review? || (balance.opening_known? && after.negative?))
          size = type.historical_key&.delete_prefix("water_")&.delete_suffix("l")&.to_i
          company.water_container_movements.create!(customer: stop.customer, stop: stop, sync_operation: sync_operation,
            actor: actor, returnable_container_type: type, size_liters: size, kind: "closure", delta: delta,
            balance_before: before, balance_after: after, applied_to_balance: !pending,
            reason: "Entregados: #{delivered}; retirados: #{returned}")
        end
      end
    rescue ContainerBalances::VisitQuantities::InvalidVisit => e
      raise InvalidVisit, e.message
    end
  end
end
