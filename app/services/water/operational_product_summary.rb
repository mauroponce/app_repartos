module Water
  class OperationalProductSummary
    def initialize(stops)
      @stops = stops.to_a
    end

    def planned
      grouped(:planned_quantity, @stops, planned: true)
    end

    def pending
      grouped(:pending_quantity, @stops.select(&:closed?))
    end

    def delivered_value
      items = lines(@stops.select(&:closed?)).select { |line| line.delivered_quantity.positive? }
      return nil if items.any? { |line| line.unit_price.nil? }

      items.sum(BigDecimal("0")) { |line| line.delivered_quantity * line.unit_price }
    end

    def delivered
      grouped(:delivered_quantity, @stops.select(&:closed?))
    end

    def planned_value
      items = @stops.flat_map do |stop|
        stop.stop_product_lines.select { |line| line.operational? || stop.dynamic_delivery_required? }
      end.select { |line| line.planned_quantity.positive? }
      return nil if items.any? { |line| line.unit_price.nil? }

      items.sum(BigDecimal("0")) { |line| line.planned_quantity * line.unit_price }
    end

    private

    def lines(stops)
      stops.flat_map { |stop| stop.stop_product_lines.to_a.select(&:operational?) }
    end

    def grouped(field, stops, planned: false)
      selected = if planned
        stops.flat_map { |stop| stop.stop_product_lines.select { |line| line.operational? || stop.dynamic_delivery_required? } }
      else
        lines(stops)
      end
      selected.each_with_object({}) do |line, result|
        quantity = line.public_send(field)
        next unless quantity.positive?

        key = [ line.product_id, line.product_name, line.sale_unit ]
        result[key] ||= { name: line.product_name, unit: line.sale_unit, quantity: 0 }
        result[key][:quantity] += quantity
      end.values.sort_by { |entry| [ entry[:name].downcase, entry[:unit] ] }
    end
  end
end
