module DriverSync
  class CatalogSnapshot
    def initialize(company:, stops:, actor:)
      @company = company
      @actor = actor
      line_product_ids = stops.flat_map { |stop| stop.stop_product_lines.map(&:product_id) }.uniq
      @products = company.products.where("active = ? OR id IN (?)", true, line_product_ids).includes(:returnable_container_type).order(:position, :id).to_a
      customer_ids = stops.map(&:customer_id).uniq
      @types = company.returnable_container_types.order(:id).to_a
    end

    def for_stop(stop)
      lines = stop.stop_product_lines.index_by(&:product_id)
      dynamic = DriverSync::DynamicDelivery.required_for_stop?(stop)
      version = stop.water_visit_version
      {
        contract_version: 3,
        additional_products_enabled: dynamic,
        products: @products.select { |product| product.active? || lines.key?(product.id) }.map do |product|
          line = lines[product.id]
          price = line ? line.unit_price : product.price
          token = if dynamic && line.nil? && product.active? && (stop.catalog_only? || product.historical_key.blank?) && price.present? && stop.status == "pending"
            StopProductLines::SignedProductSnapshot.issue(stop: stop, product: product, actor: @actor, price: price, visit_version: version)
          end
          { id: product.id, active: product.active?, snapshot_token: token, historical_key: product.historical_key, name: line&.product_name || product.name, sale_unit: line&.sale_unit || product.sale_unit,
            unit_price: price&.to_s("F"), available_for_delivery: price.present? && (product.historical_key.present? || dynamic && product.active? || line.present? && !product.active?),
            planned_quantity: line&.planned_quantity || 0, delivered_quantity: line&.delivered_quantity || 0,
            pending_quantity: line&.pending_quantity || 0,
            container_snapshot_known: line ? line.container_snapshot_known? : true,
            returnable_container_type_id: line ? line.returnable_container_type_id : product.returnable_container_type_id,
            containers_per_unit: line ? line.containers_per_unit : (product.returnable_container_type_id ? product.containers_per_unit : nil) }
        end,
        container_types: @types.map { |type| { id: type.id, name: type.name, historical_key: type.historical_key } }
      }
    end
  end
end
