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

    def apply!
      return unless @stop.company.water_enabled?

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
      if @stop.company.water_delivery?
        @stop.update!(water_pending_20l_count: @pending.fetch(20), water_pending_12l_count: @pending.fetch(12))
      end
    end

    private

    def validate_water_delivery!
      status = @payload["status"]
      @pending = SIZES.to_h { |size, suffix| [ size, integer!("water_pending_#{suffix}") ] }
      delivered_total = @quantities.values.sum(&:first)
      pending_total = @pending.values.sum
      if status == "no_purchase" && delivered_total.positive?
        raise Conflict, "Una visita sin compra no puede tener bidones entregados."
      end
      if %w[not_delivered rescheduled].include?(status) && delivered_total.positive?
        raise Conflict, "Si entregaste bidones, elegí Entregado o Entrega parcial."
      end
      if status == "delivered" && delivered_total.zero?
        raise Conflict, "Si no hubo compra, elegí Visitado sin compra."
      end
      if status == "partially_delivered" && (delivered_total.zero? || pending_total.zero?)
        raise Conflict, "Indicá bidones entregados y pendientes confirmados para una entrega parcial."
      end
      if status != "partially_delivered" && pending_total.positive?
        raise Conflict, "Los bidones pendientes sólo corresponden a una entrega parcial."
      end

      SIZES.each do |size, suffix|
        delivered, returned = @quantities.fetch(size)
        planned = @stop.public_send("water_planned_#{suffix}")
        if delivered.positive? && !@stop.company.water_sizes.include?(size)
          raise Conflict, "El formato de #{size} L no está habilitado para venta."
        end
        if delivered.positive? && @stop.public_send("water_unit_price_#{suffix}").nil?
          raise Conflict, "Falta el precio de #{size} L de esta visita."
        end
        if delivered > planned && @payload["water_extra_confirmed"] != true
          raise Conflict, "Confirmá los bidones extra de #{size} L."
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
