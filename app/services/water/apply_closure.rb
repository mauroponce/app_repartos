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
    end

    private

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
