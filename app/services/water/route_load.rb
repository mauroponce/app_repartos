module Water
  class RouteLoad
    def initialize(route)
      @route = route
    end

    def suggested
      lines = @route.stops.where.not(status: "skipped").reorder(nil).joins(:stop_product_lines)
        .where(stop_product_lines: { planned_quantity: 1.. })
        .group("stop_product_lines.product_id").sum("stop_product_lines.planned_quantity")
      lines.transform_keys(&:to_i)
    end

    def summary
      movements = @route.company.route_load_movements.where(delivery_route_id: @route.id).to_a
      sold = @route.stops.where.not(status: "skipped").reorder(nil).joins(:stop_product_lines)
        .group("stop_product_lines.product_id").sum("stop_product_lines.delivered_quantity")
      planned = suggested
      relevant_ids = (movements.filter_map(&:product_id) + sold.keys + planned.keys).uniq
      product_ids = @route.company.products.where("deleted_at IS NULL OR id IN (?)", relevant_ids).order(:position, :id).pluck(:id, :name, :sale_unit)
      products = product_ids.filter_map do |id, name, unit|
        entries = movements.select { |item| item.product_id == id }
        initial = entries.select { |item| item.kind == "initial" }.sum(&:quantity)
        replenished = entries.select { |item| item.kind == "replenishment" }.sum(&:quantity)
        loaded = initial + replenished
        recovered_products = entries.select { |item| item.kind == "customer_return" }.sum(&:quantity)
        adjusted = entries.select { |item| item.kind == "adjustment_in" }.sum(&:quantity) -
          entries.select { |item| item.kind == "adjustment_out" }.sum(&:quantity)
        returned = entries.select { |item| item.kind == "return_to_depot" }.sum(&:quantity)
        lost = entries.select { |item| %w[loss breakage].include?(item.kind) }.sum(&:quantity)
        delivered = sold.fetch(id, 0).to_i
        next if loaded.zero? && recovered_products.zero? && adjusted.zero? && returned.zero? && lost.zero? && delivered.zero? && planned.fetch(id, 0).zero?
        { id: id, name: name, unit: unit, suggested: planned.fetch(id, 0), initial: initial,
          replenished: replenished, loaded: loaded,
          recovered_products: recovered_products, adjusted: adjusted, delivered: delivered, returned: returned, lost: lost,
          available: loaded + recovered_products + adjusted - returned - lost - delivered }
      end

      recovered = Hash.new(0)
      visit_returns = Water::VisitReturns.new(@route.company)
      @route.stops.where.not(status: "skipped").includes(:sync_operations, :water_closure_corrections).each do |stop|
        visit_returns.for_stop(stop).each { |id, quantity| recovered[id] += quantity }
      end
      containers = @route.company.returnable_container_types.order(:name, :id).map do |type|
        entries = movements.select { |item| item.returnable_container_type_id == type.id }
        loaded = entries.select { |item| item.kind == "container_load" }.sum(&:quantity)
        returned = entries.select { |item| item.kind == "container_return" }.sum(&:quantity)
        lost = entries.select { |item| %w[loss breakage].include?(item.kind) }.sum(&:quantity)
        adjusted = entries.select { |item| item.kind == "adjustment_in" }.sum(&:quantity) -
          entries.select { |item| item.kind == "adjustment_out" }.sum(&:quantity)
        recovered_count = recovered.fetch(type.id, 0)
        next if loaded.zero? && returned.zero? && lost.zero? && adjusted.zero? && recovered_count.zero?
        { id: type.id, name: type.name, loaded: loaded, recovered: recovered_count,
          returned: returned, lost: lost, adjusted: adjusted,
          expected: loaded + recovered_count + adjusted - returned - lost }
      end.compact
      recovered.each do |id, count|
        next unless id.negative? && count.positive?
        containers << { id: id, name: visit_returns.name_for(id), loaded: 0, recovered: count,
          returned: 0, lost: 0, adjusted: 0, expected: count }
      end
      { products: products, containers: containers }
    end

    def physical_summary
      data = summary
      data.merge(products: self.class.physical_products(data.fetch(:products)))
    end

    def self.physical_products(rows)
      rows.select do |row|
        values = row.deep_stringify_keys
        %w[initial replenished recovered_products adjusted returned lost delivered].any? { |key| values.fetch(key, 0).to_i != 0 }
      end
    end

    def shortages_for(quantities)
      available = summary.fetch(:products).index_by { |row| row[:id] }
      quantities.filter_map do |product_id, quantity|
        count = Integer(quantity)
        next if count <= 0
        row = available[product_id.to_i]
        left = row ? row[:available] : 0
        next if left >= count
        { product_id: product_id.to_i, name: row&.fetch(:name) || @route.company.products.find(product_id).name,
          requested: count, available: left }
      end
    end
  end
end
