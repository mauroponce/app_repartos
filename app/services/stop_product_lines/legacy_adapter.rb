module StopProductLines
  class LegacyAdapter
    TRACKED_FIELDS = %w[water_planned_20l water_delivered_20l water_pending_20l_count water_unit_price_20l
      water_planned_12l water_delivered_12l water_pending_12l_count water_unit_price_12l].freeze

    def self.sync!(stop)
      return unless stop.company.water_delivery? && !stop.catalog_only?
      return unless stop.previously_new_record? || (stop.saved_changes.keys & TRACKED_FIELDS).any?

      products = stop.company.products.where(historical_key: Product::HISTORICAL_KEYS).index_by(&:historical_key)
      [ 20, 12 ].each do |size|
        product = products.fetch("water_#{size}l")
        attrs = { planned_quantity: stop.public_send("water_planned_#{size}l"),
          delivered_quantity: stop.public_send("water_delivered_#{size}l"),
          pending_quantity: stop.public_send("water_pending_#{size}l_count"),
          unit_price: stop.public_send("water_unit_price_#{size}l"), operational: true }
        line = stop.stop_product_lines.find_or_initialize_by(company: stop.company, product: product)
        next if line.new_record? && product.deleted_at?
        if line.new_record? && attrs.values_at(:planned_quantity, :delivered_quantity, :pending_quantity).all?(&:zero?) &&
            attrs[:unit_price].nil?
          next
        end

        if line.new_record?
          line.assign_attributes(product_name: product.name, sale_unit: product.sale_unit,
            returnable_container_type: product.returnable_container_type, containers_per_unit: 1, container_snapshot_known: true)
        end
        line.update!(attrs)
      end
      stop.association(:stop_product_lines).reset
    end
  end
end
