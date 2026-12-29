module IntelligentReports
  class Build
    def initialize(company:, from:, to:, kind:, compare: true)
      @company, @from, @to, @kind, @compare = company, from, to, kind, compare
    end

    def call
      source = Source.new(company: @company, from: @from, to: @to)
      metrics = Metrics.new(source).call
      breakdown = Breakdown.new(source).call
      metrics[:products] = breakdown[:product_rows].to_h { |row| [ row[:name], row[:quantity] ] }
      if @company.water_delivery?
        breakdown[:container_positions] = ContainerBalances::Insights.new(company: @company, from: @from, to: @to).call
        outcomes = CommercialOpportunities::Outcomes.new(company: @company, dates: @from..@to).call
        metrics.merge!(opportunity_contacts: outcomes[:contacts], opportunity_orders: outcomes[:orders],
          recovered_customers: outcomes[:recovered], recommendation_sales: outcomes[:sales], opportunity_revenue: outcomes[:revenue])
      end
      preliminary = preliminary?(metrics, @to)
      comparison = comparison_for(metrics) if @compare && !preliminary
      alerts = build_alerts(metrics, comparison)
      recommendations = source.opportunities.includes(:customer).order(generated_at: :desc).limit(5).map do |opportunity|
        { customer_id: opportunity.customer_id, customer: opportunity.customer.display_name,
          reason: opportunity.explanation, action: opportunity.suggested_action }
      end
      upcoming_stop_ids = @company.sync_operations.where(action: "create_order", status: "applied").where.not(stop_id: nil).select(:stop_id)
      upcoming_orders = @company.stops.where(id: upcoming_stop_ids, status: "pending",
        scheduled_date: (@to + 1.day)..(@to + 7.days)).includes(:customer).order(:scheduled_date, :id).limit(5).map do |stop|
        { customer_id: stop.customer_id, customer: stop.customer.display_name, date: stop.scheduled_date.iso8601 }
      end
      {
        kind: @kind, from: @from.iso8601, to: @to.iso8601, preliminary: preliminary,
        missing: missing_data(metrics), metrics: metrics, comparison: comparison, alerts: alerts,
        recommendations: recommendations, upcoming_orders: upcoming_orders,
        attention: attention(source, metrics), executive: executive(metrics, preliminary, alerts)
      }.merge(breakdown)
    end

    private

    def preliminary?(metrics, ending)
      metrics[:pending_routes].positive? || metrics[:pending_visits].positive? || metrics[:unresolved_operations].positive? ||
        ending >= Time.current.in_time_zone(@company.time_zone).to_date
    end

    def comparison_for(metrics)
      previous_start = case @kind
      when "monthly" then @from.prev_month.beginning_of_month
      when "weekly" then @from - 7.days
      else @from - 1.day
      end
      previous_end = @kind == "monthly" ? previous_start.end_of_month : @from - 1.day
      source = Source.new(company: @company, from: previous_start, to: previous_end)
      data = Metrics.new(source).call
      return nil if preliminary?(data, previous_end) || data[:visits].zero? || metrics[:visits].zero?

      { periods: 1, from: previous_start.iso8601, to: previous_end.iso8601,
        sales_average: data[:sales], collections_average: data[:collections], debt_end: data[:debt_end],
        visits: data[:visits], closed_visits: data[:closed_visits],
        buyers_average: data[:buyers], no_purchase_average: data[:no_purchase], failed_average: data[:failed] }
    end

    def attention(source, metrics)
      items = []
      if @company.water_delivery?
        items << { key: "transfers", label: "Transferencias por confirmar", count: metrics[:pending_transfer_count], amount: metrics[:transfers_pending] } if metrics[:pending_transfer_count].positive?
        items << { key: "reconciliations", label: "Rendiciones pendientes", count: metrics[:unreconciled_routes] } if metrics[:unreconciled_routes].positive?
        count = source.differences.count
        items << { key: "differences", label: "Rendiciones con diferencias registradas", count: count } if count.positive?
        items << { key: "debt", label: "Clientes con deuda conocida", count: metrics[:debt_customers], amount: metrics[:debt_end] } if metrics[:debt_customers].positive?
        opportunities = source.opportunities.where(kind: %w[lapsed replenishment]).distinct.count(:customer_id)
        items << { key: "opportunities", label: "Clientes para recuperar", count: opportunities } if opportunities.positive?
        declining = source.opportunities.where(kind: "decline").distinct.count(:customer_id)
        items << { key: "decline", label: "Clientes cuyo consumo disminuyó", count: declining } if declining.positive?
      end
      items << { key: "pending", label: "Visitas pendientes y repasos", count: metrics[:pending_visits], note: "Incluye #{metrics[:repasses]} repasos; cada visita se cuenta una sola vez." } if metrics[:pending_visits].positive?
      items << { key: "operations", label: "Operaciones para conciliar", count: metrics[:unresolved_operations] } if metrics[:unresolved_operations].positive?
      items
    end

    def build_alerts(metrics, comparison)
      alerts = []
      if metrics[:pending_visits].positive? && @to < Time.current.in_time_zone(@company.time_zone).to_date
        alerts << { text: "Quedaron #{metrics[:pending_visits]} visitas pendientes.", action: "Revisá las rutas antes de cerrar la jornada.", target: "reports" }
      end
      if metrics[:unreconciled_routes].positive?
        alerts << { text: "Hay #{metrics[:unreconciled_routes]} rendiciones sin confirmar.", action: "Revisá las rendiciones.", target: "reconciliations" }
      end
      if metrics[:cash_difference_count].positive? || metrics[:load_differences].positive?
        alerts << { text: "Hay diferencias en caja o carga.", action: "Revisá las rendiciones con diferencia.", target: "reconciliations" }
      end
      if metrics[:unresolved_operations].positive?
        alerts << { text: "Hay #{metrics[:unresolved_operations]} operaciones rechazadas o en conflicto.", action: "Revisá la conciliación de operaciones.", target: "reports" }
      end
      if metrics[:incidents].positive?
        alerts << { text: "Hay #{metrics[:incidents]} incidencias abiertas.", action: "Revisá las incidencias.", target: "incidents" }
      end
      if metrics[:debt_start].to_d.positive? && metrics[:debt_end] > metrics[:debt_start] * 1.25 && metrics[:debt_end] - metrics[:debt_start] >= 10_000
        alerts << { text: "La deuda conocida creció más de 25% en el período.", action: "Revisá las cuentas con saldo pendiente.", target: "accounts" }
      end
      if comparison && metrics[:visits] >= 5
        if comparison[:sales_average].to_d.positive? && metrics[:sales] < comparison[:sales_average] * 0.7
          alerts << { text: "Las ventas bajaron más de 30% frente al período anterior completo.", action: "Revisá visitas sin compra y pedidos próximos.", target: "reports" }
        end
        if metrics[:no_purchase] >= 3 && metrics[:no_purchase] > comparison[:no_purchase_average] * 1.5
          alerts << { text: "Aumentaron las visitas sin compra.", action: "Consultá a esos clientes antes de la próxima ruta.", target: "reports" }
        end
        if metrics[:failed] >= 3 && metrics[:failed] > comparison[:failed_average] * 1.5
          alerts << { text: "Aumentaron las visitas fallidas.", action: "Revisá los motivos y programá nuevos intentos.", target: "reports" }
        end
        if @kind == "weekly" && comparison[:buyers_average].to_i >= 5 && metrics[:buyers] < comparison[:buyers_average] * 0.7
          alerts << { text: "Compraron menos clientes que en semanas comparables.", action: "Revisá oportunidades de recuperación.", target: "opportunities" }
        end
      end
      alerts.first(5)
    end

    def missing_data(metrics)
      items = []
      items << "#{metrics[:pending_routes]} rutas todavía abiertas" if metrics[:pending_routes].positive?
      items << "#{metrics[:pending_visits]} visitas sin cierre" if metrics[:pending_visits].positive?
      items << "#{metrics[:unresolved_operations]} operaciones conocidas sin conciliar" if metrics[:unresolved_operations].positive?
      items << "#{metrics[:debt_unknown_customers]} clientes con saldo inicial desconocido" if metrics[:debt_unknown_customers].to_i.positive?
      items << "Las operaciones guardadas sólo en un teléfono aparecen después de sincronizar."
      items
    end

    def executive(metrics, preliminary, alerts)
      status = preliminary ? "Informe preliminar." : { "daily" => "Jornada cerrada.", "weekly" => "Semana cerrada.", "monthly" => "Mes cerrado." }.fetch(@kind)
      commercial = @company.water_delivery? ? "Ventas por $#{metrics[:sales].round(2)} y cobros confirmados por $#{metrics[:collections].round(2)}." : "Cobros registrados por $#{metrics[:collections].round(2)}. Ventas y deuda no disponibles en este perfil."
      "#{status} #{commercial} " \
        "#{metrics[:served]} clientes atendidos. #{alerts.size} situaciones para revisar."
    end
  end
end
