module Water
  class ProductSales
    CLOSED_STATUSES = %w[delivered partially_delivered no_purchase not_delivered rescheduled].freeze

    def initialize(company:, stops:)
      @lines = company.stop_product_lines.where(
        stop_id: stops.where(status: CLOSED_STATUSES).select(:id), operational: true
      ).where("delivered_quantity > 0")
    end

    def total
      total, count = @lines.pick(Arel.sql("SUM(delivered_quantity * unit_price)"), Arel.sql("COUNT(*)"))
      count.zero? ? BigDecimal("0") : total
    end

    def grouped
      @lines.group(:product_id, :product_name, :sale_unit)
        .order(:product_name, :sale_unit)
        .pluck(:product_name, :sale_unit, Arel.sql("SUM(delivered_quantity)"),
          Arel.sql("SUM(delivered_quantity * unit_price)"), Arel.sql("COUNT(*) FILTER (WHERE unit_price IS NULL)"))
    end
  end
end
