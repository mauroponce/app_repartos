module Water
  class CorrectClosure
    class InvalidCorrection < StandardError; end

    def self.dynamic?(stop)
      stop.company.water_delivery? &&
        (stop.dynamic_delivery_required? || stop.stop_product_lines.joins(:product).where(operational: true, products: { historical_key: nil }).exists? ||
          stop.water_container_movements.where(size_liters: nil).exists?)
    end

    def initialize(stop:, actor:, reason:, status:, delivered_20l:, delivered_12l:, returned_20l:, returned_12l:)
      @stop = stop
      @actor = actor
      @reason = reason
      @status = status
      @values = { 20 => [ delivered_20l, returned_20l ], 12 => [ delivered_12l, returned_12l ] }
    end

    def call
      if self.class.dynamic?(@stop)
        raise InvalidCorrection, "Esta visita incluye productos o envases dinámicos y requiere revisión administrativa."
      end

      return unless @stop.company.water_delivery? || @stop.water_planned_20l.positive? || @stop.water_planned_12l.positive? ||
        @stop.water_delivered_20l.positive? || @stop.water_delivered_12l.positive? ||
        @stop.water_returned_20l.positive? || @stop.water_returned_12l.positive?

      @stop.customer.lock!
      @values.each do |size, raw_values|
        suffix = "#{size}l"
        delivered, returned = @status == "pending" ? [ 0, 0 ] : raw_values.map { |raw| Integer(raw.to_s, 10) }
        planned = @stop.public_send("water_planned_#{suffix}")
        if delivered.negative? || returned.negative? || (!@stop.company.water_delivery? && delivered > planned)
          raise InvalidCorrection, "Revisá las cantidades de #{size} L."
        end
        if @stop.company.water_delivery? && delivered > @stop.public_send("water_delivered_#{suffix}") && !@stop.company.water_sizes.include?(size)
          raise InvalidCorrection, "El formato de #{size} L no está habilitado para nuevas entregas."
        end
        if @stop.company.water_delivery? && delivered.positive? && @stop.public_send("water_unit_price_#{suffix}").nil?
          raise InvalidCorrection, "Falta el precio de #{size} L de esta visita."
        end
        @stop.update!("water_delivered_#{suffix}" => delivered, "water_returned_#{suffix}" => returned)
      end
    rescue ArgumentError
      raise InvalidCorrection, "Indicá cantidades enteras de bidones."
    end
  end
end
