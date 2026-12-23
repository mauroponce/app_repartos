module DriverSync
  class ClosureComparison
    def self.call(company:, confirmed:, rejected:)
      new(company, confirmed&.payload || {}, rejected&.payload || {}).call
    end

    def initialize(company, confirmed, rejected)
      @company, @confirmed, @rejected = company, confirmed, rejected
    end

    def call
      products = @company.products.index_by { |product| product.id.to_s }
      types = @company.returnable_container_types.index_by { |type| type.id.to_s }
      historical_products = products.values.index_by(&:historical_key)
      historical_types = types.values.index_by(&:historical_key)
      left_products = product_entries(@confirmed, historical_products)
      right_products = product_entries(@rejected, historical_products)
      left_returns = return_entries(@confirmed, historical_types)
      right_returns = return_entries(@rejected, historical_types)
      {
        products: rows(left_products, right_products, products, "Producto"),
        returns: rows(left_returns, right_returns, types, "Envase"),
        totals: { confirmed: declared_total(@confirmed), rejected: declared_total(@rejected) }
      }
    end

    private

    def product_entries(payload, historical)
      if payload["product_lines"].is_a?(Array)
        payload["product_lines"].each_with_index.group_by do |(item, index)|
          item.is_a?(Hash) && item["product_id"].present? ? item["product_id"].to_s : "sin identificación #{index + 1}"
        end.transform_values do |items|
          items.map do |item, _|
            item.is_a?(Hash) ? item.slice("name", "delivered_quantity", "pending_quantity", "unit_price") : { "dato_inválido" => item }
          end
        end
      else
        [ 20, 12 ].each_with_object({}) do |size, result|
          delivered, pending = "water_delivered_#{size}l", "water_pending_#{size}l"
          next unless payload.key?(delivered) || payload.key?(pending)
          product = historical["water_#{size}l"]
          result[product&.id&.to_s || "histórico #{size} L"] = [ { "delivered_quantity" => payload[delivered], "pending_quantity" => payload[pending] } ]
        end
      end
    end

    def return_entries(payload, historical)
      if payload["container_returns"].is_a?(Array)
        payload["container_returns"].each_with_index.group_by do |(item, index)|
          item.is_a?(Hash) && item["container_type_id"].present? ? item["container_type_id"].to_s : "sin identificación #{index + 1}"
        end.transform_values do |items|
          items.map { |item, _| item.is_a?(Hash) ? item.slice("name", "quantity") : { "dato_inválido" => item } }
        end
      else
        [ 20, 12 ].each_with_object({}) do |size, result|
          field = "water_returned_#{size}l"
          next unless payload.key?(field)
          type = historical["water_#{size}l"]
          result[type&.id&.to_s || "histórico #{size} L"] = [ { "quantity" => payload[field] } ]
        end
      end
    end

    def rows(left, right, records, label)
      (left.keys | right.keys).sort.map do |id|
        record = records[id]
        { name: "#{label} ##{id}#{record ? " · #{record.name} (nombre actual)" : ''}",
          confirmed: left[id], rejected: right[id], different: entries_differ?(left[id], right[id]),
          incomplete: entries_incomplete?(left[id], right[id]) }
      end
    end
    def entries_differ?(left, right)
      return true if left.nil? || right.nil? || left.size != right.size
      left.zip(right).any? do |a, b|
        (a.keys | b.keys).any? do |key|
          next false if a[key].nil? || b[key].nil?
          comparable(key, a[key]) != comparable(key, b[key])
        end
      end
    end

    def entries_incomplete?(left, right)
      return true if left.nil? || right.nil? || left.size != right.size
      left.zip(right).any? { |a, b| (a.keys | b.keys).any? { |key| a[key].nil? || b[key].nil? } }
    end

    def comparable(key, value)
      return value.to_s unless %w[delivered_quantity pending_quantity unit_price quantity].include?(key)
      BigDecimal(value.to_s)
    rescue ArgumentError
      value
    end

    def declared_total(payload)
      lines = payload["product_lines"]
      return unless lines.is_a?(Array)
      lines.sum(BigDecimal("0")) do |line|
        return unless line.is_a?(Hash) && line["delivered_quantity"].present? && line["unit_price"].present?
        BigDecimal(line["delivered_quantity"].to_s) * BigDecimal(line["unit_price"].to_s)
      end
    rescue ArgumentError
      nil
    end
  end
end
