module CustomerProducts
  class LegacyQuantities
    def self.sync!(customer)
      return unless customer.company.water_delivery?
      return unless customer.company.products.current.where(historical_key: Product::HISTORICAL_KEYS).exists?

      [ 20, 12 ].each do |size|
        next unless customer.saved_change_to_attribute?("water_usual_#{size}l")
        product = customer.company.products.current.find_by(historical_key: "water_#{size}l")
        next unless product
        entry = customer.customer_products.find_or_initialize_by(product: product, company: customer.company)
        quantity = customer.public_send("water_usual_#{size}l")
        if quantity.zero?
          if entry.persisted? && entry.special_price.present?
            entry.update!(usual_quantity: nil)
          elsif entry.persisted?
            entry.destroy!
          end
        else
          entry.update!(usual_quantity: quantity)
        end
      end
      customer.association(:customer_products).reset
    end
  end
end
