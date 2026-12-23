module ContainerBalances
  class LegacyProjection
    FIELDS = %w[water_balance_20l water_balance_12l water_balance_20l_known water_balance_12l_known].freeze

    def self.sync!(customer)
      return unless customer.company.water_delivery?
      return unless customer.previously_new_record? || (customer.saved_changes.keys & FIELDS).any?

      types = customer.company.returnable_container_types.where(historical_key: Product::HISTORICAL_KEYS).index_by(&:historical_key)
      [ 20, 12 ].each do |size|
        type = types.fetch("water_#{size}l")
        balance = customer.customer_container_balances.find_or_initialize_by(company: customer.company, returnable_container_type: type)
        unless customer.previously_new_record?
          quantity_field = "water_balance_#{size}l"
          known_field = "#{quantity_field}_known"
          previous_quantity = customer.saved_change_to_attribute?(quantity_field) ? customer.attribute_before_last_save(quantity_field) : customer.public_send(quantity_field)
          previous_known = customer.saved_change_to_attribute?(known_field) ? customer.attribute_before_last_save(known_field) : customer.public_send(known_field)
          if balance.new_record? || [ balance.quantity, balance.opening_known ] != [ previous_quantity, previous_known ]
            balance.errors.add(:base, "El saldo histórico de envases no coincide con su proyección")
            raise ActiveRecord::RecordInvalid, balance
          end
        end
        balance.update!(quantity: customer.public_send("water_balance_#{size}l"), opening_known: customer.public_send("water_balance_#{size}l_known"))
      end
      customer.association(:customer_container_balances).reset
    end
  end
end
