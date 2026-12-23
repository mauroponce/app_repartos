module StopProductLines
  class IntegrityAudit
    def self.call(company:)
      raise ArgumentError, "La empresa no es de reparto de agua" unless company.water_delivery?

      missing = []
      mismatched = []
      unpriced = []
      sales_mismatches = []
      company.stops.includes(stop_product_lines: :product).find_each do |stop|
        lines = stop.stop_product_lines.index_by { |line| line.product.historical_key }
        [ 20, 12 ].each do |size|
          key = "water_#{size}l"
          expected = [ stop.public_send("water_planned_#{size}l"), stop.public_send("water_delivered_#{size}l"),
            stop.public_send("water_pending_#{size}l_count"), stop.public_send("water_unit_price_#{size}l") ]
          line = lines[key]
          needed = expected.first(3).any?(&:positive?)
          missing << [ stop.id, key ] if needed && !line
          if line && [ line.planned_quantity, line.delivered_quantity, line.pending_quantity, line.unit_price ] != expected
            mismatched << [ stop.id, key ]
          end
          unpriced << [ stop.id, key ] if expected[1].positive? && expected.last.nil?
        end
        legacy_total = [ 20, 12 ].sum(BigDecimal("0")) do |size|
          stop.public_send("water_delivered_#{size}l") * stop.public_send("water_unit_price_#{size}l").to_d
        end
        line_total = StopProductLines::SaleTotal.call(stop.stop_product_lines.select(&:operational?))
        sales_mismatches << stop.id if legacy_total != line_total
      end
      { missing: missing, mismatched: mismatched, delivered_without_price: unpriced, sales_mismatches: sales_mismatches }
    end
  end
end
