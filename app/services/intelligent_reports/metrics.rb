module IntelligentReports
  class Metrics
    def initialize(source)
      @source = source
      @company = source.company
    end

    def call
      counts = @source.planned.group(:status).count
      metrics = {
        visits: counts.values.sum, closed_visits: counts.except("pending").values.sum,
        pending_visits: counts.fetch("pending", 0),
        repasses: @source.planned.where(status: "pending").where.not(postponed_at: nil).count,
        no_purchase: counts.fetch("no_purchase", 0),
        failed: counts.fetch("not_delivered", 0) + counts.fetch("rescheduled", 0),
        served: @source.closed.where(status: %w[delivered partially_delivered no_purchase]).distinct.count(:customer_id),
        pending_routes: @source.routes.where.not(status: "completed").count,
        unresolved_operations: @source.unresolved_operations.count,
        new_customers: new_customers.count,
        sales: nil, debt_start: nil, debt_end: nil, debt_unknown_customers: nil,
        buyers: nil, transfers_pending: nil, independent_collections: nil,
        prior_debt_collections: nil, credit_sales: nil, products: {},
        unreconciled_routes: 0, cash_differences: 0, cash_difference_count: 0, load_differences: 0,
        spontaneous_sales: nil, future_orders: nil, opportunity_contacts: nil,
        opportunity_orders: nil, recovered_customers: nil, recommendation_sales: nil, opportunity_revenue: nil,
        incidents: @company.incidents.where(scheduled_date: @source.from..@source.to, status: %w[open in_progress]).count
      }
      if @company.water_delivery?
        water_metrics(metrics)
      else
        collections = @source.closed.group(:payment_method).sum(:collected_amount)
        metrics.merge!(cash: collections.fetch("cash", 0), transfers: collections.fetch("transfer", 0),
          collections: collections.values.sum, other_collections: collections.except("cash", "transfer").values.sum)
      end
      metrics
    end

    def new_customers
      ids = @source.operations.where(action: "create_customer", status: "applied").where.not(customer_id: nil).select(:customer_id)
      driver_ids = @company.sync_operations.where(action: "create_customer", status: "applied").where.not(customer_id: nil).select(:customer_id)
      @company.customers.where(created_at: @source.range).where.not(id: driver_ids).or(@company.customers.where(id: ids))
    end

    private

    def water_metrics(metrics)
      sales = @source.sales.group(:customer_id).sum(:amount)
      amounts = @source.payments.group(:method, :status).sum(:amount)
      counts = @source.payments.group(:method, :status).count
      cash = amounts.fetch([ "cash", "confirmed" ], 0.to_d)
      transfers = amounts.fetch([ "transfer", "confirmed" ], 0.to_d)
      metrics.merge!(sales: sales.values.sum, buyers: sales.values.count(&:positive?), cash: cash, transfers: transfers,
        collections: cash + transfers, other_collections: 0,
        transfers_pending: amounts.fetch([ "transfer", "pending" ], 0.to_d),
        pending_transfer_count: counts.fetch([ "transfer", "pending" ], 0),
        independent_collections: @source.confirmed_payments.where(stop_id: nil).sum(:amount),
        prior_debt_collections: @source.confirmed_payments.group(:customer_id).sum(:amount).sum { |id, amount| [ amount, [ @source.start_balances.fetch(id, 0.to_d), 0.to_d ].max ].min },
        credit_sales: [ sales.values.sum - @source.confirmed_payments.where(stop_id: @source.closed.select(:id)).sum(:amount), 0.to_d ].max,
        debt_start: @source.start_balances.values.sum { |amount| [ amount, 0.to_d ].max },
        debt_end: @source.end_balances.values.sum { |amount| [ amount, 0.to_d ].max },
        debt_customers: @source.end_balances.count { |_id, amount| amount.positive? },
        debt_unknown_customers: @company.customers.where(water_account_opening_known: false, active: true).count,
        spontaneous_sales: @source.spontaneous_operations.where(stop_id: @source.closed.select(:id)).distinct.count(:stop_id),
        future_orders: @source.operations.where(action: "create_order", status: "applied").count,
        unreconciled_routes: @source.unreconciled_routes.count,
        cash_differences: @source.reconciliations.sum(:difference),
        cash_difference_count: @source.reconciliations.where.not(difference: 0).count)
      if @company.load_control_mode != "off"
        metrics[:load_differences] = @source.reconciliations.where("load_snapshot->'differences' IS NOT NULL AND load_snapshot->'differences' NOT IN ('[]'::jsonb, '{}'::jsonb, 'null'::jsonb)").count
      end
    end
  end
end
