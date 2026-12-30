module Water
  class RecordRouteLoad
    InvalidLoad = Class.new(StandardError)

    def initialize(route:, actor:, kind:, items:, origin:, reason: nil, sync_operation: nil, occurred_at: Time.current)
      @route, @actor, @kind, @items, @origin = route, actor, kind.to_s, items, origin.to_s.strip
      @reason, @sync_operation, @occurred_at = reason.to_s.strip, sync_operation, occurred_at
    end

    def call
      @route.with_lock { create_records }
    end

    private

    def create_records
      unless @route.company.water_delivery? && @route.company.load_control_mode != "off" &&
          @actor&.active? && @actor.company_id == @route.company_id &&
          (@actor.admin? || (@actor.driver? && @route.driver_id == @actor.id &&
            @sync_operation&.user_id == @actor.id && %w[replenishment customer_return loss breakage].include?(@kind)))
        raise InvalidLoad, "No tenés permiso para registrar esta carga."
      end
      raise InvalidLoad, "La ruta ya fue rendida." if @route.route_reconciliation.present?
      raise InvalidLoad, "Indicá el origen de la mercadería." if @origin.blank?
      raise InvalidLoad, "Indicá el motivo del ajuste o la merma." if %w[loss breakage adjustment_in adjustment_out].include?(@kind) && @reason.blank?
      raise InvalidLoad, "Elegí al menos un artículo." unless @items.is_a?(Array) && @items.any?

      seen = []
      records = @items.map do |entry|
        raise InvalidLoad, "Artículo inválido." unless entry.is_a?(Hash)
        entry = entry.stringify_keys
        product_id = entry["product_id"].presence
        container_id = entry["returnable_container_type_id"].presence
        raise InvalidLoad, "Elegí un producto o un envase." if product_id.present? == container_id.present?
        item = product_id ? @route.company.products.find_by(id: product_id) :
          @route.company.returnable_container_types.find_by(id: container_id)
        raise InvalidLoad, "El artículo no pertenece a la empresa." unless item
        if product_id && item.deleted_at? && !@route.route_load_movements.exists?(product_id: item.id) &&
            !@route.stops.joins(:stop_product_lines).where(stop_product_lines: { product_id: item.id }).exists?
          raise InvalidLoad, "El producto ya no forma parte del catálogo."
        end
        key = [ product_id ? "product" : "container", item.id ]
        raise InvalidLoad, "No repitas artículos en un movimiento." if seen.include?(key)
        seen << key
        allowed = product_id ? RouteLoadMovement::PRODUCT_KINDS : RouteLoadMovement::CONTAINER_KINDS
        raise InvalidLoad, "El movimiento no corresponde al artículo." unless allowed.include?(@kind)
        quantity = Integer(entry.fetch("quantity").to_s, 10)
        raise InvalidLoad, "La cantidad debe ser positiva." unless quantity.between?(1, 2_147_483_647)
        @route.route_load_movements.new(company: @route.company, actor: @actor, kind: @kind,
          product: (item if product_id), returnable_container_type: (item if container_id),
          quantity: quantity, origin: @origin, reason: @reason.presence,
          sync_operation: @sync_operation, occurred_at: @occurred_at)
      end
      records.each(&:save!)
      records
    rescue KeyError, ArgumentError
      raise InvalidLoad, "Revisá los artículos y las cantidades."
    end
  end
end
