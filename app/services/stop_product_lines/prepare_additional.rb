module StopProductLines
  class PrepareAdditional
    def self.call(stop)
      return unless stop.company.water_delivery?

      stop.customer.customer_products.includes(:product).each do |entry|
        product = entry.product
        next if product.historical_key.present? && !stop.catalog_only? || !product.active? || entry.usual_quantity.nil?
        next if stop.stop_product_lines.exists?(product_id: product.id)

        stop.stop_product_lines.create!(company: stop.company, product: product, product_name: product.name,
          sale_unit: product.sale_unit, planned_quantity: entry.usual_quantity,
          returnable_container_type: product.returnable_container_type, containers_per_unit: product.returnable_container_type_id ? product.containers_per_unit : nil,
          container_snapshot_known: true,
          unit_price: product.price, operational: false)
      end
      stop.association(:stop_product_lines).reset
    end
  end
end
