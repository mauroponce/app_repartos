module StopProductLines
  class SaleTotal
    class InconsistentLines < StandardError; end

    def self.call(lines)
      lines.sum(BigDecimal("0")) { |line| line.delivered_quantity * line.unit_price.to_d }
    end

    def self.for_stop(stop)
      lines = if stop.association(:stop_product_lines).loaded?
        stop.stop_product_lines.select(&:operational?)
      else
        stop.stop_product_lines.includes(:product).where(operational: true).to_a
      end
      verify!(stop, lines)
      call(lines)
    end

    def self.verify!(stop, lines = nil)
      lines ||= stop.stop_product_lines.includes(:product).where(operational: true).to_a
      indexed = lines.select { |line| line.product.historical_key.present? }.index_by { |line| line.product.historical_key }
      if lines.any? { |line| (stop.catalog_only? || line.product.historical_key.blank?) && line.delivered_quantity.positive? && line.unit_price.nil? }
        raise InconsistentLines, "Hay productos entregados sin precio; revisá la visita."
      end
      return lines if stop.catalog_only?

      [ 20, 12 ].each do |size|
        key = "water_#{size}l"
        expected = [ stop.public_send("water_planned_#{size}l"), stop.public_send("water_delivered_#{size}l"),
          stop.public_send("water_pending_#{size}l_count"), stop.public_send("water_unit_price_#{size}l") ]
        line = indexed[key]
        needed = expected.first(3).any?(&:positive?)
        actual = line && [ line.planned_quantity, line.delivered_quantity, line.pending_quantity, line.unit_price ]
        if (needed && !line) || (line && actual != expected)
          raise InconsistentLines, "Las líneas de la visita no coinciden con los bidones; revisá la visita."
        end
      end
      lines
    end
  end
end
