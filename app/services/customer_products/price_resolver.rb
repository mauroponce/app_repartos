module CustomerProducts
  class PriceResolver
    def self.call(customer:, product:)
      raise ArgumentError, "El producto no pertenece a la empresa del cliente" unless customer.company_id == product.company_id

      product.price
    end

    def self.historical(customer:, size:, products: nil)
      key = "water_#{size}l"
      product = products ? products.fetch(key) : customer.company.products.find_by!(historical_key: key)
      call(customer: customer, product: product)
    end
  end
end
