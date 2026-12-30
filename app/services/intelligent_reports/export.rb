require "csv"

module IntelligentReports
  class Export
    def initialize(source:, data:)
      @source, @data = source, data
    end

    def call
      CSV.generate(col_sep: ";", encoding: "UTF-8") do |csv|
        csv << [ "Tipo", "Fecha", "Referencia", "Cliente / concepto", "Estado / medio", "Importe", "Cantidad" ]
        { sales: "Ventas registradas", collections: @source.company.water_delivery? ? "Cobros confirmados" : "Cobros registrados",
          cash: "Efectivo", transfers: "Transferencias confirmadas o registradas según perfil",
          debt_start: "Deuda conocida al inicio", debt_end: "Deuda conocida al cierre", transfers_pending: "Transferencias pendientes",
          independent_collections: "Cobranzas independientes incluidas en medios de pago",
          prior_debt_collections: "Cobros aplicables a deuda previa", credit_sales: "Ventas no cubiertas por cobros de la visita (estimado)" }.each do |key, label|
          csv << [ "Resumen", @source.to.iso8601, nil, label, @data[:preliminary] ? "Preliminar" : "Completo", amount(@data[:metrics][key]), nil ]
        end
        counts = { visits: "Visitas planificadas", closed_visits: "Visitas con resultado", pending_visits: "Visitas pendientes",
          repasses: "Repasos incluidos en pendientes", failed: "Fallidas o reprogramadas", new_customers: "Clientes nuevos" }
        if @source.company.water_delivery?
          counts.merge!(buyers: "Clientes que compraron", no_purchase: "Visitas sin compra", spontaneous_sales: "Ventas espontáneas",
            future_orders: "Pedidos futuros registrados", debt_unknown_customers: "Clientes con apertura desconocida",
            unreconciled_routes: "Rendiciones pendientes", cash_difference_count: "Rendiciones con diferencia de efectivo")
          counts[:load_differences] = "Rendiciones con diferencias de carga documentadas"
        end
        if @source.company.commercial_suggestions_enabled?
          counts.merge!(opportunity_contacts: "Clientes contactados o con resultado", opportunity_orders: "Pedidos desde oportunidades",
            recommendation_sales: "Ventas desde oportunidades", recovered_customers: "Clientes recuperados")
          csv << [ "Resumen", @source.to.iso8601, nil, "Facturación atribuida a oportunidades", nil, amount(@data[:metrics][:opportunity_revenue]), nil ]
        end
        counts.each { |key, label| csv << [ "Resumen", @source.to.iso8601, nil, label, nil, nil, @data[:metrics][key] ] }
        @data[:series].each do |item|
          csv << [ "Evolución", item[:date], nil, "Ventas registradas", nil, amount(item[:sales]), nil ] if @source.company.water_delivery?
          csv << [ "Evolución", item[:date], nil, "Cobros", nil, amount(item[:collections]), nil ]
        end
        @data[:drivers].each do |item|
          csv << [ "Repartidor", nil, item[:id], safe(item[:name]), "Ventas", amount(item[:sales]), nil ] if @source.company.water_delivery?
          csv << [ "Repartidor", nil, item[:id], safe(item[:name]), "Cobros", amount(item[:collections]), nil ]
          csv << [ "Repartidor", nil, item[:id], safe(item[:name]), "Visitas con resultado / planificadas", nil, "#{item[:closed]} / #{item[:visits]}" ]
        end
        @source.stops.includes(:customer).find_in_batches(batch_size: 200) do |stops|
          sales = @source.company.water_delivery? ? @source.sales.where(stop_id: stops.map(&:id)).group(:stop_id).sum(:amount) : {}
          stops.each do |stop|
            csv << [ "Visita", stop.scheduled_date.iso8601, stop.id, safe(stop.customer.display_name), Stop::STATUS_LABELS[stop.status],
              (stop.status == "visited" ? "No informado" : amount(@source.company.water_delivery? ? sales[stop.id] : stop.collected_amount)), nil ]
          end
        end
        if @source.company.water_delivery?
          @source.payments.includes(:customer).find_each(batch_size: 200) do |payment|
            csv << [ payment.stop_id ? "Cobro de visita" : "Cobranza independiente", payment.received_at.in_time_zone(@source.company.time_zone).to_date.iso8601,
              payment.id, safe(payment.customer.display_name), "#{Stop::PAYMENT_METHODS[payment.method]} · #{payment.status == 'pending' ? 'Pendiente' : 'Confirmado'}", amount(payment.amount), nil ]
          end
          @data[:product_rows].each { |item| csv << [ "Producto", nil, item[:id], safe(item[:name]), item[:unit], amount(item[:amount]), item[:quantity] ] }
          @data[:containers].each { |item| csv << [ "Envases de visitas", nil, nil, safe(item[:name]), "Entregados menos devueltos", nil, item[:net].nil? ? "No disponible" : item[:net] ] }
        end
      end
    end

    private

    def amount(value)
      value.nil? ? "No disponible" : value.to_d.to_s("F").tr(".", ",")
    end

    def safe(value)
      text = value.to_s
      text.match?(/\A[\s]*[=+\-@]/) ? "'#{text}" : text
    end
  end
end
