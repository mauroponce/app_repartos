module IntelligentReports
  class Details
    PAGE_SIZE = 40
    KEYS = %w[sales collections debt visits transfers independent pending repasses reconciliations differences opportunities decline operations new_customers orders spontaneous contacts opportunity_orders opportunity_sales recovered].freeze
    attr_reader :title, :columns, :total, :page, :rows

    def initialize(source:, key:, page: 1, driver_id: nil, driver_filter: false)
      @source, @key = source, key
      @page = [ page.to_i, 1 ].max
      @driver_id, @driver_filter = driver_id, driver_filter
    end

    def call
      raise ActiveRecord::RecordNotFound unless KEYS.include?(@key)
      if %w[contacts opportunity_orders opportunity_sales recovered opportunities decline].include?(@key) && !@source.company.commercial_suggestions_enabled?
        raise ActiveRecord::RecordNotFound
      end
      if %w[sales debt transfers independent reconciliations differences opportunities orders spontaneous].include?(@key) && !@source.company.water_delivery?
        raise ActiveRecord::RecordNotFound
      end
      case @key
      when "collections", "transfers", "independent" then payments
      when "debt" then debt
      when "reconciliations", "differences" then reconciliations
      when "opportunities", "decline" then opportunities
      when "operations" then operations
      when "new_customers" then customers
      when "contacts", "opportunity_orders", "opportunity_sales", "recovered" then outcomes
      else visits
      end
      self
    end

    private

    def paginate(scope)
      @total = scope.count
      @page = [ @page, [ (@total.to_f / PAGE_SIZE).ceil, 1 ].max ].min
      scope.limit(PAGE_SIZE).offset((@page - 1) * PAGE_SIZE)
    end

    def row(cells, target, id)
      { cells: cells, target: target, id: id }
    end

    def visits
      @title = { "sales" => "Ventas registradas", "visits" => "Visitas planificadas", "pending" => "Visitas pendientes y repasos", "repasses" => "Repasos pendientes", "orders" => "Pedidos futuros registrados", "spontaneous" => "Ventas espontáneas" }.fetch(@key)
      @columns = [ "Fecha", "Cliente", "Resultado", "Importe registrado" ]
      scope = @source.planned
      scope = @source.closed.where("collected_amount > 0") if @collection_detail
      scope = @source.closed.where(id: @source.sales.select(:stop_id)) if @key == "sales"
      scope = scope.where(status: "pending") if %w[pending repasses].include?(@key)
      scope = scope.where.not(postponed_at: nil) if @key == "repasses"
      scope = @source.closed.where(id: @source.spontaneous_operations.select(:stop_id)) if @key == "spontaneous"
      scope = @source.company.stops.where(id: @source.operations.where(action: "create_order", status: "applied").select(:stop_id)) if @key == "orders"
      if @driver_filter
        route_ids = @source.company.delivery_routes.where(driver_id: @driver_id).select(:id)
        scope = @driver_id.nil? ? scope.where(delivery_route_id: nil).or(scope.where(delivery_route_id: route_ids)) : scope.where(delivery_route_id: route_ids)
      end
      stops = paginate(scope).includes(:customer).order(:scheduled_date, :id).to_a
      amounts = @source.sales.where(stop_id: stops.map(&:id)).group(:stop_id).sum(:amount)
      @rows = stops.map do |stop|
        amount = @source.company.water_delivery? && %w[sales spontaneous].include?(@key) ? amounts.fetch(stop.id, 0) : stop.collected_amount
        status = stop.pending_revisit? ? "Repaso pendiente" : Stop::STATUS_LABELS.fetch(stop.status, stop.status)
        row([ stop.scheduled_date, stop.customer.display_name, status, { money: amount } ], "stop", stop.id)
      end
    end

    def payments
      unless @source.company.water_delivery?
        @key = "visits"
        @collection_detail = true
        visits
        @title = "Cobros registrados"
        return
      end
      @title = { "collections" => "Cobros confirmados", "transfers" => "Transferencias pendientes de confirmación", "independent" => "Cobranzas independientes confirmadas" }.fetch(@key)
      @columns = [ "Fecha", "Cliente", "Medio / estado", "Importe" ]
      scope = @key == "transfers" ? @source.payments.where(method: "transfer", status: "pending") : @source.confirmed_payments
      scope = scope.where(stop_id: nil) if @key == "independent"
      if @driver_filter
        ids = @source.company.delivery_routes.where(driver_id: @driver_id).select(:id)
        scope = @driver_id.nil? ? scope.where(delivery_route_id: nil).or(scope.where(delivery_route_id: ids)) : scope.where(delivery_route_id: ids)
      end
      @rows = paginate(scope).includes(:customer).order(:received_at, :id).map do |payment|
        row([ payment.received_at.in_time_zone(@source.company.time_zone).to_date, payment.customer.display_name,
          "#{payment.method == 'cash' ? 'Efectivo' : 'Transferencia'} · #{payment.status == 'pending' ? 'Pendiente' : 'Confirmado'}", { money: payment.amount } ], "account", payment.customer_id)
      end
    end

    def debt
      @title, @columns = "Deuda conocida al cierre del período", [ "Cliente", "Saldo al cierre" ]
      balances = @source.end_balances.select { |_id, amount| amount.positive? }
      @total = balances.size
      @page = [ @page, [ (@total.to_f / PAGE_SIZE).ceil, 1 ].max ].min
      ids = balances.sort_by { |id, amount| [ -amount, id ] }.map(&:first).slice((@page - 1) * PAGE_SIZE, PAGE_SIZE) || []
      customers = @source.company.customers.where(id: ids).index_by(&:id)
      @rows = ids.filter_map do |id|
        customer = customers[id]
        next unless customer

        row([ customer.display_name, { money: balances.fetch(customer.id) } ], "account", customer.id)
      end
    end

    def reconciliations
      @title = @key == "differences" ? "Rendiciones con diferencias registradas" : "Rendiciones pendientes"
      @columns = [ "Fecha", "Ruta", "Estado", "Diferencia de efectivo" ]
      scope = @key == "differences" ? @source.routes.where(id: @source.differences.select(:delivery_route_id)) : @source.unreconciled_routes
      @rows = paginate(scope).includes(:driver, :route_reconciliation).order(:scheduled_date, :id).map do |route|
        reconciliation = route.route_reconciliation
        row([ route.scheduled_date, route.driver&.name || "Sin repartidor", reconciliation ? "Rendida · diferencia documentada" : "Pendiente", { money: reconciliation&.difference } ], "reconciliation", route.id)
      end
    end

    def opportunities
      @title, @columns = @key == "decline" ? "Clientes cuyo consumo disminuyó" : "Clientes para recuperar", [ "Cliente", "Motivo", "Acción sugerida" ]
      kinds = @key == "decline" ? %w[decline] : %w[lapsed replenishment]
      @rows = paginate(@source.opportunities.where(kind: kinds)).includes(:customer).order(:generated_at, :id).map do |item|
        row([ item.customer.display_name, item.explanation, item.suggested_action ], "opportunities", nil)
      end
    end

    def operations
      @title, @columns = "Operaciones pendientes de conciliación", [ "Registrada", "Operación", "Estado", "Motivo" ]
      @rows = paginate(@source.unresolved_operations).order(:created_at, :id).map do |item|
        row([ item.created_at.in_time_zone(@source.company.time_zone).to_date, item.operation_id, item.status == "conflict" ? "Conflicto" : "Rechazada", item.error_message ], "operation", item.id)
      end
    end

    def customers
      @title, @columns = "Clientes nuevos", [ "Cliente", "Fecha de alta en servidor" ]
      @rows = paginate(Metrics.new(@source).new_customers).order(:created_at, :id).map do |customer|
        row([ customer.display_name, customer.created_at.in_time_zone(@source.company.time_zone).to_date ], "customer", customer.id)
      end
    end

    def outcomes
      engine = CommercialOpportunities::Outcomes.new(company: @source.company, dates: @source.from..@source.to)
      kind = { "contacts" => :contacts, "opportunity_orders" => :orders, "opportunity_sales" => :sales, "recovered" => :recovered }.fetch(@key)
      @title = { contacts: "Clientes contactados o con resultado", orders: "Pedidos desde oportunidades", sales: "Ventas efectivas desde oportunidades", recovered: "Clientes recuperados" }.fetch(kind)
      if %i[contacts recovered].include?(kind)
        @columns = [ "Cliente" ]
        @rows = paginate(engine.records(kind)).order(:name, :id).map { |customer| row([ customer.display_name ], "customer", customer.id) }
      else
        @columns = [ "Fecha de entrega", "Cliente", "Resultado", "Venta neta registrada" ]
        stops = paginate(engine.records(kind)).includes(:customer).order(:scheduled_date, :id).to_a
        amounts = @source.company.water_account_entries.where(stop_id: stops.map(&:id), kind: %w[sale adjustment reversal]).group(:stop_id).sum(:amount)
        @rows = stops.map { |stop| row([ stop.scheduled_date, stop.customer.display_name, Stop::STATUS_LABELS[stop.status], { money: amounts[stop.id] } ], "stop", stop.id) }
      end
    end
  end
end
