module ContainerBalances
  class IntegrityAudit
    def self.call(company:)
      raise ArgumentError, "La empresa no es de reparto de agua" unless company.water_delivery?

      result = { missing_balances: [], balance_mismatches: [], movement_type_mismatches: [],
        movement_chain_mismatches: [], last_balance_mismatches: [], unknown_with_activity: [] }
      types = company.returnable_container_types.where(historical_key: Product::HISTORICAL_KEYS).index_by(&:historical_key)
      balances = {}
      company.customers.includes(:customer_container_balances).find_each do |customer|
        entries = customer.customer_container_balances.index_by(&:returnable_container_type_id)
        entries.each_value { |entry| balances[[ customer.id, entry.returnable_container_type_id ]] = entry }
        [ 20, 12 ].each do |size|
          type = types["water_#{size}l"]
          unless type
            result[:missing_balances] << [ customer.id, "water_#{size}l" ]
            next
          end
          entry = entries[type.id]
          result[:missing_balances] << [ customer.id, type.id ] unless entry
          if entry && [ entry.quantity, entry.opening_known ] != [ customer.public_send("water_balance_#{size}l"), customer.public_send("water_balance_#{size}l_known") ]
            result[:balance_mismatches] << [ customer.id, type.id ]
          end
        end
      end
      previous = {}
      company.water_container_movements.includes(:returnable_container_type).order(:customer_id, :returnable_container_type_id, :created_at, :id).each do |movement|
        type = movement.returnable_container_type
        expected = movement.size_liters && types["water_#{movement.size_liters}l"]
        if type.nil? || (movement.size_liters && type != expected) || (movement.size_liters.nil? && type.historical_key.present?)
          result[:movement_type_mismatches] << movement.id
          next
        end
        key = [ movement.customer_id, type.id ]
        result[:movement_chain_mismatches] << movement.id if previous.key?(key) && previous[key] != movement.balance_before
        previous[key] = movement.balance_after
      end
      previous.each do |key, quantity|
        balance = balances[key]
        result[:last_balance_mismatches] << key if balance.nil? || balance.quantity != quantity
        result[:unknown_with_activity] << key if balance && !balance.opening_known?
      end
      result
    end
  end
end
