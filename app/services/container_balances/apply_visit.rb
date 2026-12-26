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
        types = company.returnable_container_types.where(id: totals.keys).index_by(&:id)
        plans = totals.filter_map do |id, values|
          delivered, returned = values.values_at(:delivered, :returned)
          next if delivered.zero? && returned.zero?
          type = types.fetch(id)
          balance = stop.customer.customer_container_balances.find_by(returnable_container_type: type)
          if !balance&.opening_known? && type.historical_key.blank? && !stop.customer.created_by_id
            raise InvalidVisit, "Confirmá el saldo inicial de #{type.name} antes de usar este envase."
          end
          unless balance || type.historical_key.blank?
            raise InvalidVisit, "El saldo de #{type.name} requiere revisión."
          end
          unless balance
            balance = stop.customer.customer_container_balances.new(company: company,
              returnable_container_type: type, quantity: 0, opening_known: false)
            balance.ledger_write = true
            balance.save!
          end
          if type.historical_key.present?
            suffix = type.historical_key.delete_prefix("water_")
            unless [ balance.quantity, balance.opening_known ] == [ stop.customer.public_send("water_balance_#{suffix}"), stop.customer.public_send("water_balance_#{suffix}_known") ]
              raise InvalidVisit, "El saldo de #{type.name} no coincide con el saldo histórico; revisalo antes del cierre."
            end
          end
          before = balance.quantity
          after = before + delivered - returned
          raise InvalidVisit, "Revisá los envases de #{type.name}: el retiro supera el saldo disponible (#{before + delivered})." if after.negative?
          raise InvalidVisit, "La cantidad de envases es demasiado grande." if after > 2_147_483_647
          [ type, balance, before, after, delivered, returned ]
        end
        plans.each do |type, balance, before, after, delivered, returned|
          size = type.historical_key&.delete_prefix("water_")&.delete_suffix("l")&.to_i
          if size
            stop.customer.update!("water_balance_#{size}l" => after) unless before == after
          else
            balance.ledger_write = true
            balance.update!(quantity: after) unless before == after
          end
          company.water_container_movements.create!(customer: stop.customer, stop: stop, sync_operation: sync_operation,
            actor: actor, returnable_container_type: type, size_liters: size, kind: "closure", delta: after - before,
            balance_before: before, balance_after: after, reason: "Entregados: #{delivered}; retirados: #{returned}")
        end
      end
    rescue ContainerBalances::VisitQuantities::InvalidVisit => e
      raise InvalidVisit, e.message
    end
  end
end
