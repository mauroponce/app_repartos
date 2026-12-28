module CustomerProducts
  class UpdateConfiguration
    class InvalidInput < StandardError; end

    def self.call(customer:, usual_rows:, price_rows:)
      raise InvalidInput, "La configuración sólo está disponible para reparto de agua." unless customer.company.water_delivery?

      usual = parse_rows(usual_rows, :quantity)
      raise InvalidInput, "Los precios especiales ya no se configuran." if Array(price_rows).any?
      prices = {}
      ids = (usual.keys | prices.keys)
      customer.with_lock do
        products = customer.company.products.where(id: ids).order(:id).lock.index_by { |p| p.id.to_s }
        raise InvalidInput, "Seleccioná productos de la empresa." unless products.size == ids.size
        existing = customer.customer_products.includes(:product).index_by { |entry| entry.product_id.to_s }
        ids.each do |id|
          product = products.fetch(id)
          old = existing[id]
          next if product.active?
          if (usual.key?(id) && (old&.usual_quantity.nil? || usual[id] != old.usual_quantity)) ||
              (prices.key?(id) && (old&.special_price.nil? || prices[id] != old.special_price))
            raise InvalidInput, "No podés agregar ni modificar productos inactivos."
          end
        end

        legacy = {}
        customer.company.products.where(historical_key: Product::HISTORICAL_KEYS).each do |product|
          legacy["water_usual_#{product.historical_key.delete_prefix('water_')}"] = usual[product.id.to_s] || 0
        end
        customer.update!(legacy)
        existing = customer.customer_products.reload.index_by { |entry| entry.product_id.to_s }
        (existing.keys | ids).each do |id|
          quantity = usual[id]
          price = existing[id]&.special_price
          entry = existing[id] || customer.customer_products.new(company: customer.company, product: products.fetch(id))
          if quantity.nil? && price.nil?
            entry.destroy! if entry.persisted?
          else
            entry.update!(usual_quantity: quantity, special_price: price)
          end
        end
        customer.association(:customer_products).reset
      end
    end

    def self.parse_rows(rows, type)
      Array(rows).each_with_object({}) do |row, result|
        id = row[:product_id].to_s
        value = row[type].to_s.strip
        next if id.blank? && value.blank?
        raise InvalidInput, "Seleccioná un producto." unless id.match?(/\A[1-9]\d*\z/)
        raise InvalidInput, "No repitas el mismo producto en una sección." if result.key?(id)
        if type == :quantity
          raise InvalidInput, "La cantidad debe ser un entero entre 0 y 2.147.483.647." unless value.match?(/\A\d{1,10}\z/) && value.to_i <= 2_147_483_647
          result[id] = value.to_i
        else
          result[id] = Products::UpdateCatalog.money(value)
        end
      end
    rescue Products::UpdateCatalog::InvalidInput => e
      raise InvalidInput, e.message
    end
    private_class_method :parse_rows
  end
end
