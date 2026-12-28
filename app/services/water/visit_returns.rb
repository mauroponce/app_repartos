module Water
  class VisitReturns
    def initialize(company)
      @types = company.returnable_container_types.to_a.index_by(&:id)
      @historical = @types.values.select { |type| type.historical_key.present? }.index_by(&:historical_key)
      @historical_ids = @historical.values.map(&:id)
    end

    def name_for(id)
      return "Bidón de agua de #{-id.to_i} L" if id.to_i.negative?
      @types[id.to_i]&.name || "Envase ##{id}"
    end

    def historical?(id)
      id.to_i.negative? || @historical_ids.include?(id.to_i)
    end

    def for_stop(stop)
      result = Hash.new(0)
      unless stop.catalog_only?
        [ 20, 12 ].each do |size|
          type = @historical["water_#{size}l"]
          quantity = stop.public_send("water_returned_#{size}l")
          result[type&.id || -size] += quantity if quantity.positive?
        end
      end
      return result unless stop.catalog_only? || stop.dynamic_delivery_required?

      correction = stop.water_closure_corrections.max_by(&:id)
      returns = correction&.after_state&.fetch("returns", nil)
      unless returns
        operation = stop.sync_operations.select { |item| item.status == "applied" && %w[close_stop create_sale].include?(item.action) }.max_by(&:id)
        returns = operation&.payload&.fetch("container_returns", []) || []
      end
      returns = returns.map { |id, quantity| { "container_type_id" => id, "quantity" => quantity } } if returns.is_a?(Hash)
      returns.each do |item|
        id = item["container_type_id"].to_i
        next if !stop.catalog_only? && @historical_ids.include?(id)
        result[id] += item["quantity"].to_i
      end
      result
    end
  end
end
