module Water
  class RecordSale
    class InvalidSale < StandardError; end

    def initialize(stop:, actor:)
      @stop, @actor = stop, actor
    end

    def call
      raise InvalidSale, "La venta sólo está disponible para reparto de agua." unless @stop.company.water_delivery?
      raise InvalidSale, "El actor no corresponde a esta empresa." unless @actor.company_id == @stop.company_id
      if @actor.driver? && @stop.delivery_route&.driver_id != @actor.id
        raise InvalidSale, "La visita no está asignada a este repartidor."
      end
      raise InvalidSale, "La visita todavía no está cerrada." unless @stop.closed?
      raise InvalidSale, "La venta ya fue registrada." if @stop.water_account_entries.where(kind: "sale").exists?

      [ 20, 12 ].each do |size|
        delivered = @stop.public_send("water_delivered_#{size}l")
        price = @stop.public_send("water_unit_price_#{size}l")
        raise InvalidSale, "Falta el precio de #{size} L de esta visita." if delivered.positive? && price.nil?
      end
      amount = @stop.water_delivered_value
      return if amount.zero?

      @stop.customer.with_lock do
        @stop.water_account_entries.create!(
          company: @stop.company, customer: @stop.customer,
          actor: @actor, kind: "sale", amount: amount
        )
      end
    rescue StopProductLines::SaleTotal::InconsistentLines => e
      raise InvalidSale, e.message
    end
  end
end
