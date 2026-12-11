class DeliveryRunLoadPlan
  Row = Data.define(:product_id, :description, :unit, :quantity, :order_count, :order_ids)

  def initialize(run:)
    @run = run
  end

  def rows
    @rows ||= begin
      totals = {}
      @run.delivery_orders.includes(:delivery_order_items).where.not(status: :cancelled).each do |order|
        order.delivery_order_items.each do |item|
          description = item.description
          key = [ item.product_id, item.unit, description ]
          total = totals[key] ||= { product_id: item.product_id, description: description, unit: item.unit, quantity: 0.to_d, order_ids: [] }
          total[:quantity] += item.quantity
          total[:order_ids] << order.id unless total[:order_ids].include?(order.id)
        end
      end
      totals.values.sort_by { |value| [ value[:description].downcase, value[:unit] ] }.map do |value|
        Row.new(**value.except(:order_ids), order_count: value[:order_ids].size, order_ids: value[:order_ids].sort)
      end
    end
  end
end
