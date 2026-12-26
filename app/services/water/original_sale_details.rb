module Water
  class OriginalSaleDetails
    def self.for(entry)
      stop = entry.stop
      return unless entry.kind == "sale" && stop

      operation = stop.sync_operations.find do |item|
        %w[close_stop create_sale].include?(item.action) && item.status == "applied" && item.payload["payload_version"].to_i == 3
      end
      entries = operation&.payload&.fetch("product_lines", nil)
      return unless entries.is_a?(Array)

      lines = stop.stop_product_lines.index_by(&:product_id)
      details = entries.filter_map do |item|
        return unless item.is_a?(Hash)
        quantity = Integer(item.fetch("delivered_quantity").to_s, 10)
        return if quantity.negative?
        next if quantity.zero?
        line = lines[Integer(item.fetch("product_id").to_s, 10)]
        price = BigDecimal(item.fetch("unit_price").to_s)
        return unless line && price.finite? && price >= 0 && line.unit_price == price

        { name: line.product_name, unit: line.sale_unit, quantity: quantity, price: price }
      end
      return unless details.sum(BigDecimal("0")) { |item| item[:quantity] * item[:price] } == entry.amount

      details
    rescue ArgumentError, KeyError, TypeError
      nil
    end
  end
end
