module Water
  class ApplyClosure
    class Conflict < StandardError; end

    SIZES = { 20 => "20l", 12 => "12l" }.freeze

    def initialize(stop:, payload:, actor:, sync_operation:)
      @stop = stop
      @payload = payload
      @actor = actor
      @sync_operation = sync_operation
    end

    def validate!
      @quantities = SIZES.to_h do |size, suffix|
        delivered = integer!("water_delivered_#{suffix}")
        returned = integer!("water_returned_#{suffix}")
        [ size, [ delivered, returned ] ]
      end

      unless @stop.company.water_enabled?
        raise Conflict, "El reparto de agua no está habilitado para esta empresa." if @quantities.values.any? { |pair| pair.any?(&:positive?) }
        return
      end

      if @stop.company.water_delivery?
        validate_water_delivery!
        return
      end

      if @payload["status"] == "partially_delivered" && SIZES.all? { |size, suffix| @quantities.fetch(size).first == @stop.public_send("water_planned_#{suffix}") } &&
          @payload["pending_packages_count"].blank? && @payload["pending_merchandise_summary"].blank?
        raise Conflict, "No quedan bidones pendientes; elegí Entregado."
      end

      SIZES.each do |size, suffix|
        delivered, returned = @quantities.fetch(size)
        planned = @stop.public_send("water_planned_#{suffix}")
        raise Conflict, "Los bidones entregados de #{size} L superan los previstos." if delivered > planned
        if %w[not_delivered rescheduled].include?(@payload["status"]) && delivered.positive?
          raise Conflict, "Si entregaste bidones de #{size} L, elegí Entregado o Entrega parcial."
        end
        if @payload["status"] == "delivered" && delivered != planned
          raise Conflict, "Indicá entrega parcial si quedan bidones de #{size} L pendientes."
        end
        available = @stop.customer.public_send("water_balance_#{suffix}") + delivered
        raise Conflict, "Revisá los envases de #{size} L: el retiro supera el saldo disponible (#{available})." if returned > available
      end
    end

    def sale_value
      @calculation.sale_value
    end

    def apply!
      return unless @stop.company.water_enabled?

      Stop.transaction do
        if @stop.company.water_delivery?
          apply_water_delivery!
        else
          apply_legacy_general!
        end
      end
    rescue ContainerBalances::ApplyVisit::InvalidVisit => e
      raise Conflict, e.message
    end

    def apply_water_delivery!
      attributes = {}
      @quantities.each do |size, (delivered, returned)|
        suffix = SIZES.fetch(size)
        attributes["water_delivered_#{suffix}"] = delivered
        attributes["water_returned_#{suffix}"] = returned
        attributes["water_pending_#{suffix}_count"] = @pending.fetch(size)
      end
      @stop.update!(attributes)
      types = @stop.company.returnable_container_types.where(historical_key: Product::HISTORICAL_KEYS).index_by(&:historical_key)
      returns = @quantities.to_h { |size, (_, returned)| [ types.fetch("water_#{size}l").id, returned ] }
      ContainerBalances::ApplyVisit.call(stop: @stop, returns: returns, actor: @actor, sync_operation: @sync_operation)
    end

    def apply_legacy_general!
      @quantities.each do |size, (delivered, returned)|
        suffix = SIZES.fetch(size)
        before = @stop.customer.public_send("water_balance_#{suffix}")
        delta = delivered - returned
        @stop.update!("water_delivered_#{suffix}" => delivered, "water_returned_#{suffix}" => returned)
        next if delivered.zero? && returned.zero?

        @stop.customer.update!("water_balance_#{suffix}" => before + delta) unless delta.zero?
        @stop.company.water_container_movements.create!(
          customer: @stop.customer, stop: @stop, sync_operation: @sync_operation,
          actor: @actor, size_liters: size, kind: "closure", delta: delta,
          balance_before: before, balance_after: before + delta,
          reason: "Entregados: #{delivered}; retirados: #{returned}"
        )
      end
    end

    private

    def validate_water_delivery!
      if @stop.stop_product_lines.joins(:product).where(operational: true, products: { historical_key: nil }).exists?
        raise Conflict, "La visita contiene productos dinámicos y requiere revisión."
      end
      status = @payload["status"]
      @pending = SIZES.to_h { |size, suffix| [ size, integer!("water_pending_#{suffix}") ] }
      begin
        lines = StopProductLines::SaleTotal.verify!(@stop).index_by { |line| line.product.historical_key }
      rescue StopProductLines::SaleTotal::InconsistentLines => e
        raise Conflict, e.message
      end
      @calculation = StopProductLines::ClosureCalculation.new(
        status: status, extra_confirmed: @payload["water_extra_confirmed"] == true,
        items: SIZES.map do |size, suffix|
          StopProductLines::ClosureCalculation::Item.new(
            product_id: lines["water_#{suffix}"]&.product_id, label: "#{size} L", planned_quantity: @stop.public_send("water_planned_#{suffix}"),
            delivered_quantity: @quantities.fetch(size).first, pending_quantity: @pending.fetch(size),
            unit_price: lines["water_#{suffix}"]&.unit_price || @stop.public_send("water_unit_price_#{suffix}")
          )
        end
      )
      begin
        @calculation.validate!
      rescue StopProductLines::ClosureCalculation::InvalidClosure => e
        raise Conflict, e.message
      end

      SIZES.each do |size, suffix|
        delivered, returned = @quantities.fetch(size)
        if delivered.positive? && !@stop.company.water_sizes.include?(size)
          raise Conflict, "El formato de #{size} L no está habilitado para venta."
        end
        available = @stop.customer.public_send("water_balance_#{suffix}") + delivered
        if returned > available
          raise Conflict, "Revisá los envases de #{size} L: el retiro supera el saldo disponible (#{available})."
        end
      end
    end

    def integer!(field)
      raw = @payload[field]
      value = raw.nil? || raw == "" ? 0 : Integer(raw.to_s, 10)
      raise Conflict, "Indicá una cantidad válida para #{field}." if value.negative?
      value
    rescue ArgumentError
      raise Conflict, "Indicá una cantidad válida para #{field}."
    end
  end
end
