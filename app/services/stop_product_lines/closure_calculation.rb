module StopProductLines
  class ClosureCalculation
    class InvalidClosure < StandardError; end
    Item = Struct.new(:product_id, :label, :planned_quantity, :delivered_quantity, :pending_quantity, :unit_price, keyword_init: true)

    def initialize(status:, items:, extra_confirmed: false)
      @status, @items, @extra_confirmed = status, items, extra_confirmed
    end

    def validate!
      raise InvalidClosure, "Estado de cierre inválido." unless %w[delivered no_purchase partially_delivered not_delivered rescheduled].include?(@status)
      ids = @items.filter_map(&:product_id)
      raise InvalidClosure, "No repitas productos en la visita." if ids.uniq.size != ids.size
      @items.each do |item|
        unless [ item.planned_quantity, item.delivered_quantity, item.pending_quantity ].all? { |value| value.is_a?(Integer) && value.between?(0, 2_147_483_647) }
          raise InvalidClosure, "Indicá cantidades enteras no negativas para #{item.label}."
        end
        raise InvalidClosure, "Falta el precio de #{item.label} de esta visita." if item.delivered_quantity.positive? && item.unit_price.nil?
        if item.unit_price && (!item.unit_price.is_a?(BigDecimal) || item.unit_price.negative? || item.unit_price.round(2) != item.unit_price)
          raise InvalidClosure, "El precio de #{item.label} no es válido."
        end
        raise InvalidClosure, "Confirmá los productos extra de #{item.label}." if item.delivered_quantity > item.planned_quantity && !@extra_confirmed
      end
      delivered = @items.sum(&:delivered_quantity)
      pending = @items.sum(&:pending_quantity)
      raise InvalidClosure, "Una visita sin compra no puede tener productos entregados." if @status == "no_purchase" && delivered.positive?
      if %w[not_delivered rescheduled].include?(@status) && delivered.positive?
        raise InvalidClosure, "Si entregaste productos, elegí Entregado o Entrega parcial."
      end
      raise InvalidClosure, "Si no hubo compra, elegí Visitado sin compra." if @status == "delivered" && delivered.zero?
      if @status == "partially_delivered" && (delivered.zero? || pending.zero?)
        raise InvalidClosure, "Indicá productos entregados y pendientes confirmados para una entrega parcial."
      end
      raise InvalidClosure, "Los productos pendientes sólo corresponden a una entrega parcial." if @status != "partially_delivered" && pending.positive?
    end

    def sale_value
      StopProductLines::SaleTotal.call(@items)
    end
  end
end
