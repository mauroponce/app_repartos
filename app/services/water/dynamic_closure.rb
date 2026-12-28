module Water
  class DynamicClosure
    def initialize(stop:, payload:, actor:, sync_operation:, validated_visit_version: nil)
      @stop, @payload, @actor, @sync_operation = stop, payload, actor, sync_operation
      @validated_visit_version = validated_visit_version
    end

    def validate!
      products, returns = @payload.values_at("product_lines", "container_returns")
      raise ApplyClosure::Conflict, "Indicá productos y devoluciones como listas." unless products.is_a?(Array) && returns.is_a?(Array)
      if %w[water_delivered_20l water_delivered_12l water_pending_20l water_pending_12l water_returned_20l water_returned_12l].any? { |key| @payload.key?(key) }
        raise ApplyClosure::Conflict, "No combines cantidades de contratos diferentes."
      end
      StopProductLines::SaleTotal.verify!(@stop)
      @entries = {}
      @lines = @stop.stop_product_lines.includes(:product).index_by(&:product_id)
      products.each do |item|
        raise ApplyClosure::Conflict, "Producto inválido." unless item.is_a?(Hash)
        id = positive_id(item["product_id"])
        raise ApplyClosure::Conflict, "No repitas productos." if @entries.key?(id)
        product = @stop.company.products.find_by(id: id)
        raise ApplyClosure::Conflict, "Producto ajeno a la empresa." unless product
        line = @lines[id] || new_line(product, item)
        raise ApplyClosure::Conflict, "La configuración histórica de envases requiere revisión." unless line.container_snapshot_known?
        price = Products::UpdateCatalog.money(item["unit_price"])
        raise ApplyClosure::Conflict, "El precio de la visita cambió; pedí revisión a administración." unless line.unit_price == price
        delivered = quantity(item["delivered_quantity"])
        pending = quantity(item["pending_quantity"])
        if product.historical_key.present? && delivered.positive? && !product.active?
          raise ApplyClosure::Conflict, "El formato histórico no está habilitado para venta."
        end
        @entries[id] = [ line, delivered, pending ]
      end
      if @lines.values.any? { |line| (line.product.historical_key.blank? || @stop.catalog_only?) && line.operational? }
        raise ApplyClosure::Conflict, "La visita contiene líneas operativas que requieren revisión."
      end
      @returns = {}
      returns.each do |item|
        raise ApplyClosure::Conflict, "Devolución inválida." unless item.is_a?(Hash)
        id = positive_id(item["container_type_id"])
        raise ApplyClosure::Conflict, "No repitas tipos de envase." if @returns.key?(id)
        raise ApplyClosure::Conflict, "Tipo de envase ajeno a la empresa." unless @stop.company.returnable_container_types.exists?(id: id)
        @returns[id] = quantity(item["quantity"])
      end
      @calculation = StopProductLines::ClosureCalculation.new(status: @payload["status"], extra_confirmed: @payload["water_extra_confirmed"] == true,
        items: @entries.values.map do |line, delivered, pending|
          StopProductLines::ClosureCalculation::Item.new(product_id: line.product_id, label: line.product_name,
            planned_quantity: line.planned_quantity, delivered_quantity: delivered, pending_quantity: pending, unit_price: line.unit_price)
        end)
      @calculation.validate!
    rescue Products::UpdateCatalog::InvalidInput, StopProductLines::ClosureCalculation::InvalidClosure, StopProductLines::SaleTotal::InconsistentLines => e
      raise ApplyClosure::Conflict, e.message
    end

    def sale_value
      @calculation.sale_value
    end

    def apply!
      attrs = {}
      [ 20, 12 ].each do |size|
        next if @stop.catalog_only?
        product = @stop.company.products.find_by!(historical_key: "water_#{size}l")
        _, delivered, pending = @entries[product.id] || [ nil, 0, 0 ]
        attrs["water_delivered_#{size}l"] = delivered
        attrs["water_pending_#{size}l_count"] = pending
        attrs["water_returned_#{size}l"] = @returns.fetch(product.returnable_container_type_id, 0)
      end
      @stop.update!(attrs)
      @entries.each_value do |line, delivered, pending|
        next if line.product.historical_key.present? && !@stop.catalog_only?
        line.dynamic_closure_write = true
        line.assign_attributes(operational: true, delivered_quantity: delivered, pending_quantity: pending)
        line.save!
      end
      ContainerBalances::ApplyVisit.call(stop: @stop, returns: @returns, actor: @actor, sync_operation: @sync_operation)
    rescue ContainerBalances::ApplyVisit::InvalidVisit => e
      raise ApplyClosure::Conflict, e.message
    end

    private

    def new_line(product, item)
      if product.historical_key.present? && !@stop.catalog_only?
        suffix = product.historical_key.delete_prefix("water_")
        price = @stop.public_send("water_unit_price_#{suffix}")
        return @stop.stop_product_lines.new(company: @stop.company, product: product, product_name: product.name,
          sale_unit: product.sale_unit, planned_quantity: @stop.public_send("water_planned_#{suffix}"), unit_price: price,
          returnable_container_type: product.returnable_container_type, containers_per_unit: 1, container_snapshot_known: true, operational: true)
      end
      snapshot = StopProductLines::SignedProductSnapshot.verify(token: item["snapshot_token"], stop: @stop, product: product, actor: @actor, visit_version: @validated_visit_version)
      raise ApplyClosure::Conflict, "No se pudo verificar el precio y los envases del producto; pedí revisión." unless snapshot
      if snapshot["type_id"] && !@stop.company.returnable_container_types.exists?(id: snapshot["type_id"])
        raise ApplyClosure::Conflict, "El tipo de envase congelado ya no está disponible; pedí revisión."
      end
      @stop.stop_product_lines.new(company: @stop.company, product: product, product_name: snapshot.fetch("name"),
        sale_unit: snapshot.fetch("sale_unit"), planned_quantity: 0, unit_price: snapshot.fetch("price"),
        returnable_container_type_id: snapshot["type_id"], containers_per_unit: snapshot["factor"], container_snapshot_known: true)
    end

    def quantity(raw)
      value = Integer(raw.to_s, 10)
      raise ArgumentError unless value.between?(0, 2_147_483_647)
      value
    rescue ArgumentError, TypeError
      raise ApplyClosure::Conflict, "Indicá cantidades enteras no negativas."
    end

    def positive_id(raw)
      text = raw.to_s
      raise ApplyClosure::Conflict, "Identificador inválido." unless text.match?(/\A[1-9]\d{0,18}\z/) && text.to_i <= 9_223_372_036_854_775_807
      text.to_i
    end
  end
end
