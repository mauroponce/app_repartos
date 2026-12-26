module DriverSync
  class CreateOpportunity
    class InvalidOpportunity < StandardError; end

    def initialize(company:, user:, payload:, action:, recorded_at:)
      @company, @user, @payload, @action, @recorded_at = company, user, payload, action, recorded_at
    end

    def call
      raise InvalidOpportunity, "Esta operación sólo está disponible para empresas de agua." unless @company.water_delivery?
      raise InvalidOpportunity, "La operación requiere una sesión de repartidor activa." unless @user.driver? && @user.active?
      enabled = @action == "create_order" ? @company.driver_orders_enabled? : @company.driver_spontaneous_sales_enabled?
      raise InvalidOpportunity, "La empresa no habilitó esta operación para repartidores." unless enabled

      today = Time.current.in_time_zone(@company.time_zone).to_date
      date = Date.iso8601(@payload.fetch("scheduled_date").to_s)
      recorded_at = @recorded_at || Time.current
      recorded_date = recorded_at.in_time_zone(@company.time_zone).to_date
      unless recorded_date.between?(today - 30.days, today) && recorded_at <= Time.current + 5.minutes
        raise InvalidOpportunity, "La fecha de registro no corresponde a una operación offline reciente. Pedí revisión a administración."
      end
      if @action == "create_sale" && date != recorded_date
        raise InvalidOpportunity, "La venta debe corresponder a la jornada en que se registró."
      end
      if @action == "create_order" && date < recorded_date
        raise InvalidOpportunity, "La entrega del pedido no puede preceder a su registro."
      end

      route = if @action == "create_sale"
        @company.delivery_routes.where(driver_id: @user.id, scheduled_date: date, status: %w[published in_progress completed])
          .find_by(id: @payload["delivery_route_id"])
      end
      raise InvalidOpportunity, "Elegí una ruta activa de tu jornada." if @action == "create_sale" && !route
      route&.lock!
      if route&.status == "completed"
        raise InvalidOpportunity, "La ruta ya fue rendida; pedí ayuda a administración." if route.route_reconciliation.present?
        route.update!(status: "in_progress", completed_at: nil)
        route.record_event!(kind: "started", description: "Ruta reabierta para venta espontánea", actor: @user)
      end

      customer = DriverSync.resolve_customer(company: @company, user: @user, payload: @payload)
      raise InvalidOpportunity, "El cliente ya no está disponible para este repartidor." unless customer
      customer.lock!
      if @company.stops.where(customer_id: customer.id, scheduled_date: date, status: "pending").exists?
        raise InvalidOpportunity, "El cliente ya tiene una visita pendiente para esa fecha. Usá esa visita."
      end
      if @action == "create_sale" && !customer.water_account_opening_known?
        raise InvalidOpportunity, "El saldo del cliente no está confirmado. Conectate y pedí revisión a administración."
      end

      entries = validated_products(customer)
      returns = validated_returns(customer, entries)
      attributes = { company: @company, customer: customer, scheduled_date: date,
        delivery_route: route, status: "pending", water_demand_confirmed: true,
        dynamic_delivery_mode_override: true, notes: @payload["notes"].to_s.strip.presence,
        water_unit_price_20l: effective_historical_price(customer, "water_20l"),
        water_unit_price_12l: effective_historical_price(customer, "water_12l") }
      entries.each do |entry|
        key = entry[:product].historical_key
        attributes["water_planned_#{key.delete_prefix('water_')}"] = entry[:quantity] if key.present?
      end
      attributes[:position] = (route.stops.maximum(:position) || 0) + 1 if route
      stop = @company.stops.create!(attributes)
      entries.each do |entry|
        product = entry[:product]
        next if product.historical_key.present?

        stop.stop_product_lines.create!(company: @company, product: product, product_name: product.name,
          sale_unit: product.sale_unit, planned_quantity: entry[:quantity], unit_price: entry[:price],
          returnable_container_type: product.returnable_container_type,
          containers_per_unit: product.returnable_container_type_id ? product.containers_per_unit : nil,
          container_snapshot_known: true, operational: false)
      end
      return [ stop, nil ] if @action == "create_order"

      closure = {
        "stop_id" => stop.id, "payload_version" => 3, "water_visit_version" => stop.water_visit_version,
        "status" => "delivered", "water_extra_confirmed" => false,
        "product_lines" => entries.map { |entry| {
          "product_id" => entry[:product].id, "delivered_quantity" => entry[:quantity],
          "pending_quantity" => 0, "unit_price" => entry[:price].to_s("F")
        } },
        "container_returns" => returns,
        "payments" => @payload["payments"],
        "transfer_reference" => @payload["transfer_reference"],
        "overpayment_confirmed" => @payload["overpayment_confirmed"],
        "overpayment_reason" => @payload["overpayment_reason"],
        "driver_notes" => @payload["notes"],
        "opportunity_kind" => "spontaneous_sale"
      }
      [ stop, closure ]
    rescue KeyError, ArgumentError
      raise InvalidOpportunity, "Revisá la fecha, los productos y las cantidades."
    end

    private

    def validated_products(customer)
      raw = @payload["products"]
      raise InvalidOpportunity, "Elegí al menos un producto." unless raw.is_a?(Array) && raw.any?
      ids = []
      raw.map do |item|
        raise InvalidOpportunity, "Producto inválido." unless item.is_a?(Hash)
        id = positive_integer(item["product_id"])
        raise InvalidOpportunity, "No repitas productos." if ids.include?(id)
        ids << id
        product = @company.products.find_by(id: id, active: true)
        raise InvalidOpportunity, "El producto ya no está disponible." unless product
        quantity = positive_integer(item["quantity"])
        price = customer.customer_products.find_by(product_id: id)&.special_price || product.price
        raise InvalidOpportunity, "El producto no tiene precio confirmado." if price.nil?
        expected = BigDecimal(item.fetch("unit_price").to_s)
        unless expected.finite? && expected >= 0 && expected.round(2) == expected && expected == price
          raise InvalidOpportunity, "El precio de #{product.name} cambió. Conectate para actualizarlo."
        end
        if @action == "create_sale" && product.returnable_container_type_id && !product.historical_key && !customer.created_by_id
          balance = customer.customer_container_balances.find_by(returnable_container_type_id: product.returnable_container_type_id)
          raise InvalidOpportunity, "Confirmá el saldo de envases antes de vender #{product.name}." unless balance&.opening_known?
        end
        { product: product, quantity: quantity, price: price }
      end
    end

    def validated_returns(customer, entries)
      raw = @payload["container_returns"] || []
      raise InvalidOpportunity, "Revisá los envases devueltos." unless raw.is_a?(Array)
      ids = []
      raw.map do |item|
        raise InvalidOpportunity, "Devolución inválida." unless item.is_a?(Hash)
        id = positive_integer(item["container_type_id"])
        raise InvalidOpportunity, "No repitas tipos de envase." if ids.include?(id)
        ids << id
        type = @company.returnable_container_types.find_by(id: id)
        raise InvalidOpportunity, "Tipo de envase no disponible." unless type
        balance = customer.customer_container_balances.find_by(returnable_container_type_id: id)
        quantity = nonnegative_integer(item["quantity"])
        incoming = entries.sum do |entry|
          entry[:product].returnable_container_type_id == id ? entry[:quantity] * entry[:product].containers_per_unit : 0
        end
        unless balance&.opening_known? || customer.created_by_id && quantity <= (balance&.quantity || 0).to_i + incoming
          raise InvalidOpportunity, "Confirmá el saldo de #{type.name} antes de retirar envases."
        end
        { "container_type_id" => id, "quantity" => quantity }
      end
    end

    def effective_historical_price(customer, key)
      product = @company.products.find_by(historical_key: key)
      customer.customer_products.find_by(product_id: product.id)&.special_price || product.price
    end

    def positive_integer(value)
      number = Integer(value.to_s, 10)
      raise InvalidOpportunity, "Indicá cantidades enteras positivas." unless number.between?(1, 2_147_483_647)
      number
    end

    def nonnegative_integer(value)
      number = Integer(value.to_s, 10)
      raise InvalidOpportunity, "Indicá cantidades enteras no negativas." unless number.between?(0, 2_147_483_647)
      number
    end
  end
end
