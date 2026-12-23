module DriverSync
  class CatalogSnapshot
    def initialize(company:, stops:)
      @company = company
      @products = company.products.where(active: true).includes(:returnable_container_type).order(:position, :id).to_a
      customer_ids = stops.map(&:customer_id).uniq
      @customer_products = company.customer_products.where(customer_id: customer_ids).index_by { |entry| [ entry.customer_id, entry.product_id ] }
      @balances = company.customer_container_balances.where(customer_id: customer_ids).index_by { |entry| [ entry.customer_id, entry.returnable_container_type_id ] }
      @types = company.returnable_container_types.order(:id).to_a
    end

    def for_stop(stop)
      lines = stop.stop_product_lines.index_by(&:product_id)
      {
        contract_version: 3,
        additional_products_enabled: false,
        products: @products.map do |product|
          line = lines[product.id]
          special = @customer_products[[ stop.customer_id, product.id ]]&.special_price
          price = line ? line.unit_price : (special.nil? ? product.price : special)
          { id: product.id, historical_key: product.historical_key, name: line&.product_name || product.name, sale_unit: line&.sale_unit || product.sale_unit,
            unit_price: price&.to_s("F"), available_for_delivery: product.historical_key.present?,
            planned_quantity: line&.planned_quantity || 0, delivered_quantity: line&.delivered_quantity || 0,
            pending_quantity: line&.pending_quantity || 0,
            container_snapshot_known: line ? line.container_snapshot_known? : true,
            returnable_container_type_id: line ? line.returnable_container_type_id : product.returnable_container_type_id,
            containers_per_unit: line ? line.containers_per_unit : (product.returnable_container_type_id ? product.containers_per_unit : nil) }
        end,
        container_types: @types.map do |type|
          balance = @balances[[ stop.customer_id, type.id ]]
          { id: type.id, name: type.name, opening_known: balance&.opening_known? || false,
            quantity: balance&.opening_known? ? balance.quantity : nil }
        end
      }
    end
  end
end
