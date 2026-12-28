module StopProductLines
  class IntegrityAudit
    def self.call(company:)
      raise ArgumentError, "La empresa no es de reparto de agua" unless company.water_delivery?

      missing = []
      mismatched = []
      unpriced = []
      sales_mismatches = []
      additional_sales = []
      additional_unpriced = []
      company.stops.includes(stop_product_lines: :product).find_each do |stop|
        if stop.catalog_only?
          stop.stop_product_lines.each do |line|
            additional_unpriced << [ stop.id, line.product_id ] if line.operational? && line.delivered_quantity.positive? && line.unit_price.nil?
          end
          next
        end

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
        extra_lines = stop.stop_product_lines.select { |line| line.operational? && line.product.historical_key.blank? && line.delivered_quantity.positive? }
        additional_sales << stop.id if extra_lines.any?
        extra_lines.each { |line| additional_unpriced << [ stop.id, line.product_id ] if line.unit_price.nil? }
        line_total = StopProductLines::SaleTotal.call(stop.stop_product_lines.select { |line| line.operational? && line.product.historical_key.present? })
        sales_mismatches << stop.id if legacy_total != line_total
      end
      { missing: missing, mismatched: mismatched, delivered_without_price: unpriced, sales_mismatches: sales_mismatches,
        additional_sales: additional_sales, additional_unpriced: additional_unpriced }
    end
  end
end
