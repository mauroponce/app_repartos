module IntelligentReports
  class Build
    def initialize(company:, from:, to:, kind:, compare: true)
      @company, @from, @to, @kind, @compare = company, from, to, kind, compare
      zone = Time.find_zone!(company.time_zone)
      @range = zone.local(from.year, from.month, from.day)...zone.local((to + 1).year, (to + 1).month, (to + 1).day)
    end

    def call
      routes = @company.delivery_routes.where(scheduled_date: @from..@to).where.not(status: "cancelled")
      stops = @company.stops.where(delivery_route_id: routes.select(:id)).where.not(status: "skipped")
      closed = stops.where(status: %w[delivered partially_delivered no_purchase not_delivered rescheduled])
      attended = closed.where(status: %w[delivered partially_delivered no_purchase])
      sale_entries = @company.water_account_entries.where(stop_id: closed.select(:id), kind: %w[sale adjustment reversal])
      sales_by_customer = sale_entries.group(:customer_id).sum(:amount)
      sales_total = sales_by_customer.values.sum
      payments = @company.water_payments.where(received_at: @range).where.not(status: "rejected")
      confirmed = payments.where(status: "confirmed")
      products = @company.stop_product_lines.where(stop_id: closed.select(:id), operational: true)
        .where("delivered_quantity > 0").group(:product_name).sum(:delivered_quantity)
      operational_ops = @company.sync_operations.where(status: "applied")
        .where("COALESCE(client_recorded_at, processed_at) >= ? AND COALESCE(client_recorded_at, processed_at) < ?", @range.begin, @range.end)
      orders = operational_ops.where(action: "create_order").count
      spontaneous = operational_ops.where(action: "create_sale").count
      outcomes = CommercialOpportunities::Outcomes.new(company: @company, dates: @from..@to).call
      end_balances = debt_balances_at(@range.end, @to + 1.day)
      start_balances = debt_balances_at(@range.begin, @from)
      balance = end_balances.values.sum { |amount| [ amount, 0.to_d ].max }
      debt_start = start_balances.values.sum { |amount| [ amount, 0.to_d ].max }
      prior_debt_collections = confirmed.group(:customer_id).sum(:amount).sum do |customer_id, amount|
        [ amount, [ start_balances.fetch(customer_id, 0.to_d), 0.to_d ].max ].min
      end
      pending_routes = routes.where.not(status: "completed").count
      pending_visits = stops.where(status: "pending").count
      reconciliations = @company.route_reconciliations.where(delivery_route_id: routes.select(:id))
      worked_route_ids = stops.distinct.pluck(:delivery_route_id) |
        @company.water_payments.where(delivery_route_id: routes.select(:id)).distinct.pluck(:delivery_route_id)
      differences = reconciliations.where.not(difference: 0)
      load_differences = reconciliations.to_a.count do |reconciliation|
        snapshot = reconciliation.load_snapshot
        snapshot.present? && snapshot["differences"].present?
      end
      unresolved = @company.sync_operations.where(status: %w[conflict rejected], resolved_at: nil)
        .where("COALESCE(client_recorded_at, processed_at) >= ? AND COALESCE(client_recorded_at, processed_at) < ?", @range.begin, @range.end).count
      new_driver_customers = operational_ops.where(action: "create_customer").where.not(customer_id: nil).distinct.count(:customer_id)
      new_office_customers = @company.customers.where(created_by_id: nil, created_at: @range).count
      incidents = @company.incidents.where(scheduled_date: @from..@to, status: %w[open in_progress]).count
      opportunities = @company.commercial_opportunities.where(status: "pending").where("generated_at < ?", @range.end)
        .joins(:customer).where(customers: { active: true }).includes(:customer)
      opportunities = opportunities.none unless @company.commercial_suggestions_enabled?
      opportunities = opportunities.order(Arel.sql("CASE kind WHEN 'lapsed' THEN 0 WHEN 'replenishment' THEN 1 WHEN 'decline' THEN 2 ELSE 3 END"),
        generated_at: :desc).limit(5)
      metrics = {
        sales: sales_total, products: products, served: attended.distinct.count(:customer_id),
        buyers: sales_by_customer.values.count(&:positive?), no_purchase: closed.where(status: "no_purchase").count,
        failed: closed.where(status: %w[not_delivered rescheduled]).count, pending_visits: pending_visits,
        visits: stops.count, spontaneous_sales: spontaneous, new_customers: new_driver_customers + new_office_customers,
        future_orders: orders, cash: confirmed.where(method: "cash").sum(:amount),
        transfers: confirmed.where(method: "transfer").sum(:amount),
        transfers_pending: payments.where(method: "transfer", status: "pending").sum(:amount),
        independent_collections: confirmed.where(stop_id: nil).sum(:amount),
        prior_debt_collections: prior_debt_collections,
        credit_sales: [ sales_total - confirmed.where(stop_id: closed.select(:id)).sum(:amount), 0.to_d ].max,
        debt_start: debt_start, debt_end: balance, debt_unknown_customers: @company.customers.where(water_account_opening_known: false, active: true).count,
        pending_routes: pending_routes, unreconciled_routes: routes.where(id: worked_route_ids, status: "completed")
          .where.not(id: reconciliations.select(:delivery_route_id)).count,
        cash_differences: differences.sum(:difference), cash_difference_count: differences.count,
        load_differences: load_differences,
        unresolved_operations: unresolved, incidents: incidents,
        opportunity_contacts: outcomes[:contacts], opportunity_orders: outcomes[:orders],
        recovered_customers: outcomes[:recovered], recommendation_sales: outcomes[:sales],
        opportunity_revenue: outcomes[:revenue]
      }
      preliminary = pending_routes.positive? || pending_visits.positive? || @to >= Time.current.in_time_zone(@company.time_zone).to_date
      comparison = comparison_for(metrics) if @compare && !preliminary
      alerts = build_alerts(metrics, comparison)
      recommendations = opportunities.map do |opportunity|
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
        executive: executive(metrics, preliminary, alerts)
      }
    end

    private

    def debt_balances_at(cutoff, date)
      known_ids = @company.customers.where(water_account_opening_known: true).select(:id)
      entries = @company.water_account_entries.where(customer_id: known_ids)
        .joins("LEFT JOIN water_payments report_payments ON report_payments.id = water_account_entries.payment_id")
        .joins("LEFT JOIN stops report_stops ON report_stops.id = water_account_entries.stop_id")
        .where("(water_account_entries.payment_id IS NOT NULL AND report_payments.received_at < :cutoff) OR " \
          "(water_account_entries.payment_id IS NULL AND water_account_entries.stop_id IS NOT NULL AND report_stops.scheduled_date < :date) OR " \
          "(water_account_entries.payment_id IS NULL AND water_account_entries.stop_id IS NULL AND water_account_entries.created_at < :cutoff)",
          cutoff: cutoff, date: date)
      entries.group(:customer_id).sum(:amount)
    end

    def comparison_for(metrics)
      span = (@to - @from).to_i + 1
      candidates = (1..4).filter_map do |weeks|
        baseline = self.class.new(company: @company, from: @from - weeks.weeks, to: @to - weeks.weeks,
          kind: @kind, compare: false).call
        data = baseline[:metrics]
        next if baseline[:preliminary] || data[:visits].zero?
        next if metrics[:visits].positive? && !(data[:visits].to_f / metrics[:visits]).between?(0.7, 1.3)

        data
      end
      return nil if candidates.size < 2

      { periods: candidates.size, sales_average: candidates.sum { |item| item[:sales] } / candidates.size,
        collections_average: candidates.sum { |item| item[:cash] + item[:transfers] } / candidates.size,
        buyers_average: candidates.sum { |item| item[:buyers] }.to_f / candidates.size,
        no_purchase_average: candidates.sum { |item| item[:no_purchase] }.to_f / candidates.size,
        failed_average: candidates.sum { |item| item[:failed] }.to_f / candidates.size }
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
      if metrics[:debt_start].positive? && metrics[:debt_end] > metrics[:debt_start] * 1.25 && metrics[:debt_end] - metrics[:debt_start] >= 10_000
        alerts << { text: "La deuda conocida creció más de 25% en el período.", action: "Revisá las cuentas con saldo pendiente.", target: "accounts" }
      end
      if comparison && metrics[:visits] >= 5
        if comparison[:sales_average].positive? && metrics[:sales] < comparison[:sales_average] * 0.7
          alerts << { text: "Las ventas bajaron más de 30% frente a #{comparison[:periods]} jornadas comparables.", action: "Revisá visitas sin compra y pedidos próximos.", target: "reports" }
        end
        if metrics[:no_purchase] >= 3 && metrics[:no_purchase] > comparison[:no_purchase_average] * 1.5
          alerts << { text: "Aumentaron las visitas sin compra.", action: "Consultá a esos clientes antes de la próxima ruta.", target: "reports" }
        end
        if metrics[:failed] >= 3 && metrics[:failed] > comparison[:failed_average] * 1.5
          alerts << { text: "Aumentaron las visitas fallidas.", action: "Revisá los motivos y programá nuevos intentos.", target: "reports" }
        end
        if @kind == "weekly" && comparison[:buyers_average] >= 5 && metrics[:buyers] < comparison[:buyers_average] * 0.7
          alerts << { text: "Compraron menos clientes que en semanas comparables.", action: "Revisá oportunidades de recuperación.", target: "opportunities" }
        end
      end
      alerts.first(5)
    end

    def missing_data(metrics)
      items = []
      items << "#{metrics[:pending_routes]} rutas todavía abiertas" if metrics[:pending_routes].positive?
      items << "#{metrics[:pending_visits]} visitas sin cierre" if metrics[:pending_visits].positive?
      items << "#{metrics[:debt_unknown_customers]} clientes con saldo inicial desconocido" if metrics[:debt_unknown_customers].positive?
      items << "Las operaciones guardadas sólo en un teléfono aparecen después de sincronizar."
      items
    end

    def executive(metrics, preliminary, alerts)
      status = preliminary ? "Informe preliminar." : (@kind == "weekly" ? "Semana cerrada." : "Jornada cerrada.")
      "#{status} Ventas por $#{metrics[:sales].round(2)} y cobros confirmados por $#{(metrics[:cash] + metrics[:transfers]).round(2)}. " \
        "#{metrics[:served]} clientes atendidos. #{alerts.size} situaciones para revisar."
    end
  end
end
