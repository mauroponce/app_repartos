module StopProductLines
  class SaleTotal
    class InconsistentLines < StandardError; end

    def self.call(lines)
      lines.sum(BigDecimal("0")) { |line| line.delivered_quantity * line.unit_price.to_d }
    end

    def self.for_stop(stop)
      lines = stop.stop_product_lines.includes(:product).where(operational: true).to_a
      verify!(stop, lines)
      call(lines)
    end

    def self.verify!(stop, lines = nil)
      lines ||= stop.stop_product_lines.includes(:product).where(operational: true).to_a
      indexed = lines.index_by { |line| line.product.historical_key }
      raise InconsistentLines, "Hay productos operativos que requieren revisión." if indexed.key?(nil)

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
