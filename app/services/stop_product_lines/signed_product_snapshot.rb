module StopProductLines
  class SignedProductSnapshot
    PURPOSE = "water_delivery_product_snapshot_v1".freeze

    def self.issue(stop:, product:, actor:, price: nil, visit_version: nil)
      raise ArgumentError, "Producto o repartidor inválido." unless stop.company.water_delivery? && product.company_id == stop.company_id &&
        actor.company_id == stop.company_id && actor.driver? && stop.delivery_route&.driver_id == actor.id && stop.status == "pending" && product.active?
      price ||= CustomerProducts::PriceResolver.call(customer: stop.customer, product: product)
      raise ArgumentError, "El producto no tiene precio." if price.nil?

      verifier.generate({ "company_id" => stop.company_id, "stop_id" => stop.id, "customer_id" => stop.customer_id,
        "driver_id" => actor.id, "product_id" => product.id, "visit_version" => (visit_version || stop.water_visit_version), "name" => product.name, "sale_unit" => product.sale_unit,
        "price" => price.to_s("F"), "type_id" => product.returnable_container_type_id,
        "factor" => product.returnable_container_type_id ? product.containers_per_unit : nil }, purpose: PURPOSE, expires_in: 7.days)
    end

    def self.verify(token:, stop:, product:, actor:, visit_version: nil)
      data = verifier.verified(token.to_s, purpose: PURPOSE)
      return unless data.is_a?(Hash) && data.values_at("company_id", "stop_id", "customer_id", "driver_id", "product_id") ==
        [ stop.company_id, stop.id, stop.customer_id, actor.id, product.id ]
      return unless data["visit_version"] == (visit_version || stop.water_visit_version)
      data
    rescue ActiveSupport::MessageVerifier::InvalidSignature, ArgumentError
      nil
    end

    def self.verifier
      Rails.application.message_verifier(PURPOSE)
    end
    private_class_method :verifier
  end
end
