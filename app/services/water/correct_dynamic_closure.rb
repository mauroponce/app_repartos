module Water
  # Correcciones internas de cierres v3; no altera la operación original del repartidor.
  class CorrectDynamicClosure
    class InvalidCorrection < StandardError; end

    MAX_QUANTITY = 2_147_483_647
    MAX_ID = 9_223_372_036_854_775_807
    UUID = /\A[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\z/i

    def initialize(stop:, actor:, correction_id: nil, expected_version: nil, reason: nil, status: nil, quantities: nil, returns: nil, pending_quantities: nil, expected_retry_version: nil)
      @stop, @actor, @correction_id, @version = stop, actor, correction_id.to_s, expected_version.to_s
      @reason, @status = reason.to_s.strip, status.to_s
      @quantities, @returns = quantities, returns
      @pending_quantities, @retry_version = pending_quantities, expected_retry_version.to_s
    end

    def review
      authorize_actor!
      WaterClosureCorrection.transaction do
        @stop.lock!
        @stop.customer.lock!
        authorize_actor!
        original, before = verified_states!
        { original: original, before: before, sale_before: sale_value(before), container_before: totals(before),
          retry_stop_id: @retry&.id, retry_version: @retry&.water_visit_version }
      end
    end

    def preview
      request = normalized_request!
      WaterClosureCorrection.transaction do
        @stop.lock!
        @stop.customer.lock!
        authorize!
        prepared = prepare!(request)
        prepared.merge(container_before: totals(prepared[:before]), container_after: totals(prepared[:after]))
      end
    end

    def call
      request = normalized_request!
      WaterClosureCorrection.transaction do
        @stop.lock!
        @stop.customer.lock!
        authorize!
        existing = WaterClosureCorrection.find_by(company_id: @stop.company_id, correction_id: @correction_id)
        if existing
          unless existing.stop_id == @stop.id && existing.actor_id == @actor.id && existing.request_data == request
            raise InvalidCorrection, "La clave de corrección ya se usó para otra solicitud."
          end
          next existing
        end
        prepared = prepare!(request)
        operation, before, after, difference = prepared.values_at(:operation, :before, :after, :difference)
        correction = @stop.water_closure_corrections.create!(company: @stop.company, actor: @actor,
          sync_operation: operation, correction_id: @correction_id, reason: @reason,
          request_data: request, before_state: before, after_state: after, sale_difference: difference)
        apply_container_changes!(correction, before, after)
        apply_lines!(after)
        apply_retry!(after) if @retry
        record_retry_correction!(correction, before, after) if @retry
        if difference.nonzero?
          @stop.water_account_entries.create!(company: @stop.company, customer: @stop.customer,
            actor: @actor, water_closure_correction: correction, kind: "adjustment", amount: difference, reason: @reason)
        end
        @stop.touch
        correction
      end
    rescue ActiveRecord::RecordNotUnique
      raise InvalidCorrection, "La clave de corrección ya se usó para otra solicitud."
    end

    private

    def authorize_actor!
      unless Company.where(id: @stop.company_id, active: true, business_type: "water_delivery").exists? &&
          User.where(id: @actor&.id, company_id: @stop.company_id, role: "admin", active: true).exists?
        raise InvalidCorrection, "Sólo administración de esta empresa puede corregir la visita."
      end
    end

    def authorize!
      authorize_actor!
      raise InvalidCorrection, "Indicá un motivo de al menos 10 caracteres." if @reason.length < 10
      raise InvalidCorrection, "Identificador de corrección inválido." unless UUID.match?(@correction_id)
      raise InvalidCorrection, "Estado de corrección inválido." unless %w[delivered no_purchase partially_delivered].include?(@status)
    end

    def normalized_request!
      authorize!
      request = { "version" => @version, "reason" => @reason, "status" => @status,
        "quantities" => normalize_map(@quantities), "returns" => normalize_map(@returns) }
      if @status == "partially_delivered"
        request["retry_version"] = @retry_version
        request["pending_quantities"] = normalize_map(@pending_quantities)
      end
      request
    end

    def verified_states!
      validate_visit!
      operation, original = original_state!
      before = effective_history!(operation, original)
      verify_effective!(before)
      verify_retry!(before) if @retry
      [ original, before, operation ]
    end

    def prepare!(request)
      raise InvalidCorrection, "La visita cambió; volvé a consultar su versión." unless @stop.water_visit_version == @version
      original, before, operation = verified_states!
      if @retry && (@retry_version.empty? || @retry.water_visit_version != @retry_version)
        raise InvalidCorrection, "El reintento cambió; volvé a consultar su versión."
      end
      after = corrected_state(before, request)
      old_sale = sale_value(before)
      new_sale = sale_value(after)
      difference = new_sale - old_sale
      raise InvalidCorrection, "El ajuste de venta supera el importe permitido." if difference.abs > BigDecimal("9999999999.99")
      { operation: operation, original: original, before: before, after: after,
        sale_before: old_sale, sale_after: new_sale, difference: difference }
    end

    def normalize_map(map)
      raise InvalidCorrection, "Indicá cantidades por identificador." unless map.is_a?(Hash)
      map.each_with_object({}) do |(key, raw), result|
        id = Integer(key.to_s, 10)
        value = Integer(raw.to_s, 10)
        raise ArgumentError unless id.between?(1, MAX_ID) && value.between?(0, MAX_QUANTITY) && !result.key?(id.to_s)
        result[id.to_s] = value
      end.sort.to_h
    rescue ArgumentError, TypeError
      raise InvalidCorrection, "Indicá identificadores y cantidades enteras válidas."
    end

    def validate_visit!
      unless %w[delivered no_purchase partially_delivered].include?(@stop.status) && @stop.dynamic_delivery_required? && (@stop.status == "partially_delivered" || @stop.rescheduled_to_date.nil?)
        raise InvalidCorrection, "Sólo se pueden corregir cierres dinámicos entregados o sin compra, sin reprogramación."
      end
      moved_delivery = @stop.delivery_attempts.includes(delivery: :stop).any? { |attempt| attempt.delivery.stop_id != @stop.id }
      linked = @stop.incidents.where.not(rescheduled_stop_id: nil).to_a
      if @stop.status == "partially_delivered" && linked.one?
        @incident = linked.first
        @incident.lock!
        @retry = @stop.company.stops.lock.find(@incident.rescheduled_stop_id)
        @retry.delivery_route&.lock!
      end
      if moved_delivery || (@stop.status == "partially_delivered" ? @retry.nil? : linked.any?) ||
          @stop.company.incidents.where(rescheduled_stop_id: @stop.id).exists?
        raise InvalidCorrection, "La visita tiene un reintento vinculado; concilialo antes de corregir."
      end
    end

    def verify_retry!(state)
      unless @incident.outcome == "partial" && @stop.rescheduled_to_date == @retry.scheduled_date && @retry.customer_id == @stop.customer_id && @retry.status == "pending" &&
          (@retry.delivery_route.nil? || @retry.delivery_route.status == "draft") &&
          @retry.sync_operations.where(action: "close_stop", status: "applied").none? &&
          @retry.water_account_entries.none? && @retry.water_payments.none? && @retry.collected_amount.to_d.zero? &&
          @retry.rescheduled_to_date.nil? && @retry.water_container_movements.none? &&
          @retry.incidents.where.not(rescheduled_stop_id: nil).none? && @retry.delivery_attempts.none? &&
          @stop.company.incidents.where(rescheduled_stop_id: @retry.id).count == 1
        raise InvalidCorrection, "El reintento ya no está disponible para corregir."
      end
      unless @retry.water_visit_version == @retry_version || @retry_version.empty?
        raise InvalidCorrection, "El reintento cambió; volvé a consultar su versión."
      end
      lines = @retry.stop_product_lines.includes(:product).index_by(&:product_id)
      state.fetch("products").each do |id, product|
        line = lines[id.to_i]
        pending = product.fetch("pending_quantity")
        next if line.nil? && pending.zero?
        unless line && line.planned_quantity == pending && line.delivered_quantity.zero? && line.pending_quantity.zero? &&
            line.unit_price&.to_s("F") == product["price"] && line.returnable_container_type_id == product["container_type_id"] &&
            line.containers_per_unit == product["containers_per_unit"] && line.container_snapshot_known? &&
            line.product_name == product["name"] && line.sale_unit == product["unit"]
          raise InvalidCorrection, "Los productos del reintento no coinciden con la visita."
        end
      end
      if lines.values.any? { |line| line.planned_quantity.positive? && !state["products"].key?(line.product_id.to_s) }
        raise InvalidCorrection, "El reintento contiene productos ajenos al cierre."
      end
    end

    def apply_retry!(state)
      attrs = {}
      [ 20, 12 ].each do |size|
        product = @stop.company.products.find_by!(historical_key: "water_#{size}l")
        attrs["water_planned_#{size}l"] = state.fetch("products").dig(product.id.to_s, "pending_quantity") || 0
      end
      @retry.update!(attrs)
      state.fetch("products").each do |id, product|
        source = @stop.stop_product_lines.find_by!(product_id: id)
        next if source.product.historical_key.present?
        line = @retry.stop_product_lines.find_or_initialize_by(product_id: id)
        if line.new_record?
          line.assign_attributes(company: @stop.company, product_name: product["name"], sale_unit: product["unit"],
            unit_price: product["price"], returnable_container_type_id: product["container_type_id"],
            containers_per_unit: product["containers_per_unit"], container_snapshot_known: true, operational: false)
        end
        line.update!(planned_quantity: product.fetch("pending_quantity"))
      end
      @retry.touch
      summary = state.fetch("products").values.filter_map { |p| "#{p['pending_quantity']} #{p['name']}" if p.fetch("pending_quantity").positive? }.join(" y ")
      @incident.update!(pending_merchandise_summary: summary)
    end

    def record_retry_correction!(correction, before, after)
      old_products = before.fetch("products")
      new_products = after.fetch("products")
      changes = old_products.filter_map do |id, product|
        old_quantity = product.fetch("pending_quantity")
        new_quantity = new_products.fetch(id).fetch("pending_quantity")
        "#{product['name']}: #{old_quantity} → #{new_quantity}" if old_quantity != new_quantity
      end
      return if changes.empty?

      @incident.incident_events.create!(company: @stop.company, actor: @actor, actor_name: @actor.name,
        kind: "note", description: "Corrección ##{correction.id} del reintento ##{@retry.id}: #{changes.join(', ')}.",
        occurred_at: Time.current)
    end

    def original_state!
      operations = @stop.sync_operations.where(action: %w[close_stop create_sale], status: "applied").to_a
      raise InvalidCorrection, "No se pudo identificar el cierre original." unless operations.one?
      operation = operations.first
      payload = operation.payload
      unless payload.is_a?(Hash) && payload["payload_version"].to_i == 3 && %w[delivered no_purchase partially_delivered].include?(payload["status"]) &&
          payload["product_lines"].is_a?(Array) && payload["container_returns"].is_a?(Array)
        raise InvalidCorrection, "El cierre original no tiene productos y devoluciones verificables."
      end
      lines = @stop.stop_product_lines.includes(:product, :returnable_container_type).index_by(&:product_id)
      products = {}
      payload["product_lines"].each do |item|
        raise InvalidCorrection, "Producto original inválido." unless item.is_a?(Hash)
        id = Integer(item.fetch("product_id").to_s, 10)
        line = lines[id]
        price = BigDecimal(item.fetch("unit_price").to_s)
        delivered = quantity(item.fetch("delivered_quantity"))
        pending = quantity(item.fetch("pending_quantity"))
        unless line&.operational? && line.container_snapshot_known? && line.unit_price && price.finite? &&
            price == line.unit_price && (payload["status"] == "partially_delivered" || pending.zero?) && !products.key?(id.to_s)
          raise InvalidCorrection, "Los productos o precios del cierre original no coinciden con la visita."
        end
        if line.returnable_container_type_id.nil? != line.containers_per_unit.nil? ||
            (line.returnable_container_type_id && line.returnable_container_type&.company_id != @stop.company_id) ||
            (line.product.historical_key.present? && (line.returnable_container_type&.historical_key != line.product.historical_key || line.containers_per_unit != 1))
          raise InvalidCorrection, "La configuración histórica de envases no coincide con el cierre."
        end
        products[id.to_s] = { "quantity" => delivered, "price" => price.to_s("F"),
          "line_id" => line.id, "container_type_id" => line.returnable_container_type_id,
          "containers_per_unit" => line.containers_per_unit, "name" => line.product_name, "unit" => line.sale_unit }
        products[id.to_s]["pending_quantity"] = pending if payload["status"] == "partially_delivered"
      end
      returns = {}
      payload["container_returns"].each do |item|
        raise InvalidCorrection, "Devolución original inválida." unless item.is_a?(Hash)
        id = Integer(item.fetch("container_type_id").to_s, 10)
        raise ArgumentError unless id.between?(1, MAX_ID)
        raise InvalidCorrection, "Devolución original inválida." if returns.key?(id.to_s) || !@stop.company.returnable_container_types.exists?(id: id)
        returns[id.to_s] = quantity(item.fetch("quantity"))
      end
      original = { "status" => payload["status"], "products" => products, "returns" => returns }
      check_outcome!(original)
      verify_original_movements!(operation, original)
      sale = @stop.water_account_entries.where(kind: "sale").to_a
      expected = sale_value(original)
      unless expected.zero? ? sale.empty? : sale.one? && sale.first.amount == expected
        raise InvalidCorrection, "La venta original no coincide con el cierre."
      end
      [ operation, original ]
    rescue KeyError, ArgumentError, TypeError
      raise InvalidCorrection, "El cierre original está incompleto o tiene cantidades o precios inválidos."
    end

    def quantity(raw)
      value = Integer(raw.to_s, 10)
      raise ArgumentError unless value.between?(0, MAX_QUANTITY)
      value
    end

    def totals(state)
      result = Hash.new(0)
      state.fetch("products").each_value do |product|
        id, factor = product.values_at("container_type_id", "containers_per_unit")
        next unless id
        raise InvalidCorrection, "La configuración histórica de envases es inválida." unless factor.is_a?(Integer) && factor.positive?
        result[id.to_s] += product.fetch("quantity") * factor
      end
      state.fetch("returns").each { |id, value| result[id] -= value }
      raise InvalidCorrection, "La cantidad de envases es demasiado grande." if result.values.any? { |v| v.abs > MAX_QUANTITY }
      result
    end

    def verify_original_movements!(operation, original)
      expected = totals(original)
      movements = @stop.water_container_movements.where(sync_operation: operation, kind: "closure").to_a
      actual = movements.index_by { |movement| movement.returnable_container_type_id.to_s }
      active_ids = original.fetch("products").values.filter_map { |p| p["container_type_id"].to_s if p["container_type_id"] && p["quantity"].positive? }
      active_ids += original.fetch("returns").filter_map { |id, value| id if value.positive? }
      unless movements.size == actual.size && actual.keys.sort == active_ids.uniq.sort &&
          actual.all? { |id, movement| movement.delta == expected[id] && movement.customer_id == @stop.customer_id }
        raise InvalidCorrection, "Los movimientos originales de envases no coinciden con el cierre."
      end
    end

    def effective_history!(operation, original)
      if @stop.water_container_movements.where(kind: "correction", water_closure_correction_id: nil).exists?
        raise InvalidCorrection, "La visita tiene correcciones anteriores que requieren revisión."
      end
      state = original
      @stop.water_closure_corrections.order(:id).each do |correction|
        unless correction.sync_operation_id == operation.id && correction.before_state == state
          raise InvalidCorrection, "El historial de correcciones está incompleto."
        end
        next_state = correction.after_state
        difference = sale_value(next_state) - sale_value(state)
        entries = correction.water_account_entries.to_a
        unless correction.sale_difference == difference && (difference.zero? ? entries.empty? : entries.one? && entries.first.amount == difference)
          raise InvalidCorrection, "Los ajustes de cuenta no coinciden con el historial."
        end
        old_totals, new_totals = totals(state), totals(next_state)
        expected = (old_totals.keys | new_totals.keys).to_h { |id| [ id, new_totals[id] - old_totals[id] ] }.reject { |_, delta| delta.zero? }
        movements = correction.water_container_movements.to_a
        actual = movements.to_h { |movement| [ movement.returnable_container_type_id.to_s, movement.delta ] }
        unless movements.size == actual.size && actual == expected
          raise InvalidCorrection, "Los ajustes de envases no coinciden con el historial."
        end
        state = next_state
      end
      state
    end

    def verify_effective!(state)
      raise InvalidCorrection, "El resultado vigente no coincide con el historial." unless @stop.status == state.fetch("status")
      lines = @stop.stop_product_lines.includes(:product).index_by(&:product_id)
      state.fetch("products").each do |id, product|
        line = lines[id.to_i]
        actual = line && [ line.id, line.delivered_quantity, line.pending_quantity, line.unit_price&.to_s("F"),
          line.returnable_container_type_id, line.containers_per_unit, line.product_name, line.sale_unit ]
        expected = [ product["line_id"], product["quantity"], product.fetch("pending_quantity", 0), product["price"], product["container_type_id"],
          product["containers_per_unit"], product["name"], product["unit"] ]
        raise InvalidCorrection, "Las líneas vigentes no coinciden con el historial." unless line&.operational? && actual == expected
      end
      if lines.values.any? { |line| line.operational? && ((line.pending_quantity.positive? || line.delivered_quantity.positive?) && !state["products"].key?(line.product_id.to_s)) }
        raise InvalidCorrection, "La visita contiene productos ajenos al cierre original."
      end
      [ 20, 12 ].each do |size|
        type = @stop.company.returnable_container_types.find_by!(historical_key: "water_#{size}l")
        unless @stop.public_send("water_returned_#{size}l") == state.fetch("returns").fetch(type.id.to_s, 0)
          raise InvalidCorrection, "Las devoluciones vigentes no coinciden con el historial."
        end
      end
      StopProductLines::SaleTotal.verify!(@stop, lines.values.select(&:operational?))
    rescue StopProductLines::SaleTotal::InconsistentLines, ActiveRecord::RecordNotFound
      raise InvalidCorrection, "Las líneas históricas no coinciden con la visita."
    end

    def corrected_state(before, request)
      products = before.fetch("products").deep_dup
      unless request["quantities"].keys.sort == products.keys.sort
        raise InvalidCorrection, "Indicá las cantidades de todos los productos del cierre, sin agregar productos."
      end
      allowed_types = (before.fetch("returns").keys + products.values.filter_map { |p| p["container_type_id"]&.to_s }).uniq
      unless (request["returns"].keys - allowed_types).empty? && (before.fetch("returns").keys - request["returns"].keys).empty?
        raise InvalidCorrection, "Indicá las devoluciones existentes y sólo envases del cierre."
      end
      if before["status"] == "partially_delivered"
        unless @status == "partially_delivered" && request["pending_quantities"].keys.sort == products.keys.sort
          raise InvalidCorrection, "La visita debe seguir parcial y tener cantidades pendientes por producto."
        end
      elsif @status == "partially_delivered"
        raise InvalidCorrection, "No se puede cambiar el resultado a entrega parcial."
      end
      products.each do |id, product|
        product["quantity"] = request["quantities"].fetch(id)
        product["pending_quantity"] = request["pending_quantities"].fetch(id) if @retry
      end
      result = { "status" => @status, "products" => products, "returns" => request["returns"] }
      check_outcome!(result)
      totals(result)
      result
    end

    def check_outcome!(state)
      delivered = state.fetch("products").values.sum { |p| p.fetch("quantity") }
      pending = state.fetch("products").values.sum { |p| p.fetch("pending_quantity", 0) }
      if state["status"] == "delivered" && delivered.zero? || state["status"] == "no_purchase" && delivered.positive? ||
          state["status"] == "partially_delivered" && (delivered.zero? || pending.zero?)
        raise InvalidCorrection, "El resultado no coincide con las cantidades entregadas."
      end
    end

    def sale_value(state)
      state.fetch("products").values.sum(BigDecimal("0")) { |product| product.fetch("quantity") * BigDecimal(product.fetch("price")) }
    end

    def apply_container_changes!(correction, before, after)
      old_totals, new_totals = totals(before), totals(after)
      (old_totals.keys | new_totals.keys).sort.each do |id|
        difference = new_totals[id] - old_totals[id]
        next if difference.zero?
        type = @stop.company.returnable_container_types.find_by!(id: id)
        balance = @stop.customer.customer_container_balances.find_by(returnable_container_type: type)
        raise InvalidCorrection, "Confirmá el saldo inicial de #{type.name}." unless balance&.opening_known?
        old_balance = balance.quantity
        new_balance = old_balance + difference
        raise InvalidCorrection, "La corrección deja un saldo inválido de #{type.name}." unless new_balance.between?(0, MAX_QUANTITY)
        size = type.historical_key&.delete_prefix("water_")&.delete_suffix("l")&.to_i
        if size
          suffix = "#{size}l"
          unless old_balance == @stop.customer.public_send("water_balance_#{suffix}") && @stop.customer.public_send("water_balance_#{suffix}_known")
            raise InvalidCorrection, "El saldo histórico de #{type.name} no coincide."
          end
          @stop.customer.update!("water_balance_#{suffix}" => new_balance)
        else
          balance.ledger_write = true
          balance.update!(quantity: new_balance)
        end
        @stop.water_container_movements.create!(company: @stop.company, customer: @stop.customer, actor: @actor,
          water_closure_correction: correction, returnable_container_type: type, size_liters: size, kind: "correction",
          delta: difference, balance_before: old_balance, balance_after: new_balance, reason: @reason)
      end
    end

    def apply_lines!(state)
      attributes = { status: state.fetch("status"), failure_reason: nil }
      [ 20, 12 ].each do |size|
        product = @stop.company.products.find_by!(historical_key: "water_#{size}l")
        attributes["water_pending_#{size}l_count"] = state.fetch("products").dig(product.id.to_s, "pending_quantity") || 0
        attributes["water_delivered_#{size}l"] = state.fetch("products").dig(product.id.to_s, "quantity") || 0
        attributes["water_returned_#{size}l"] = state.fetch("returns").fetch(product.returnable_container_type_id.to_s, 0)
      end
      @stop.update!(attributes)
      state.fetch("products").each do |id, product|
        line = @stop.stop_product_lines.includes(:product).find_by!(product_id: id)
        next if line.product.historical_key.present?
        line.dynamic_closure_write = true
        line.update!(delivered_quantity: product.fetch("quantity"), pending_quantity: product.fetch("pending_quantity", 0))
      end
    end
  end
end
