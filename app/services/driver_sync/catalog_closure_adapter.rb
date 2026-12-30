module DriverSync
  class CatalogClosureAdapter
    class InvalidPayload < StandardError; end
    class PriceConflict < StandardError; end

    def self.call(stop:, payload:)
      new(stop, payload).call
    end

    def initialize(stop, payload)
      @stop, @payload = stop, payload
    end

    def call
      products = @payload["product_lines"]
      returns = @payload["container_returns"]
      raise InvalidPayload, "Indicá productos y devoluciones como listas." unless products.is_a?(Array) && returns.is_a?(Array)

      legacy_fields = %w[water_delivered_20l water_delivered_12l water_pending_20l water_pending_12l water_returned_20l water_returned_12l]
      raise InvalidPayload, "No combines cantidades de contratos diferentes." if legacy_fields.any? { |key| @payload.key?(key) }
      result = @payload.except("product_lines", "container_returns").merge("payload_version" => 2)
      legacy_fields.each { |field| result[field] = 0 }
      product_ids = []
      products.each do |item|
        raise InvalidPayload, "Producto inválido." unless item.is_a?(Hash)
        id = identifier!(item["product_id"])
        raise InvalidPayload, "No repitas productos." if product_ids.include?(id)
        product_ids << id
        product = @stop.company.products.find_by(id: id)
        raise InvalidPayload, "Producto no disponible para esta empresa." unless product&.historical_key.present?
        suffix = product.historical_key.delete_prefix("water_")
        line = @stop.stop_product_lines.find_by(product_id: id)
        raise InvalidPayload, "El producto ya no forma parte de esta visita." if product.deleted_at? && line.nil?
        expected = line ? line.unit_price : @stop.public_send("water_unit_price_#{suffix}")
        price = decimal!(item["unit_price"])
        raise PriceConflict, "El precio de la visita cambió; pedí revisión a administración." if expected.nil? || price != expected
        result["water_delivered_#{suffix}"] = quantity!(item["delivered_quantity"])
        result["water_pending_#{suffix}"] = quantity!(item["pending_quantity"])
      end
      type_ids = []
      returns.each do |item|
        raise InvalidPayload, "Devolución inválida." unless item.is_a?(Hash)
        id = identifier!(item["container_type_id"])
        raise InvalidPayload, "No repitas tipos de envase." if type_ids.include?(id)
        type_ids << id
        type = @stop.company.returnable_container_types.find_by(id: id)
        raise InvalidPayload, "Tipo de envase no disponible para esta empresa." unless Product::HISTORICAL_KEYS.include?(type&.historical_key)
        result["water_returned_#{type.historical_key.delete_prefix('water_')}"] = quantity!(item["quantity"])
      end
      result
    end

    private

    def identifier!(value)
      number = Integer(value.to_s, 10)
      raise ArgumentError unless number.positive?
      number
    rescue ArgumentError, TypeError
      raise InvalidPayload, "Identificador inválido."
    end

    def quantity!(value)
      number = Integer(value.to_s, 10)
      raise ArgumentError unless number.between?(0, 2_147_483_647)
      number
    rescue ArgumentError, TypeError
      raise InvalidPayload, "Indicá cantidades enteras no negativas."
    end

    def decimal!(value)
      amount = BigDecimal(value.to_s)
      raise ArgumentError unless amount.finite? && amount >= 0 && amount.round(2) == amount
      amount
    rescue ArgumentError, TypeError
      raise InvalidPayload, "Indicá el precio confirmado para cada producto."
    end
  end
end
