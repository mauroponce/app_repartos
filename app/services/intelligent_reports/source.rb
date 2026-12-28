module IntelligentReports
  class Source
    CLOSED_STATUSES = %w[delivered partially_delivered no_purchase not_delivered rescheduled].freeze
    attr_reader :company, :from, :to, :range

    def initialize(company:, from:, to:)
      @company, @from, @to = company, from, to
      zone = Time.find_zone!(company.time_zone)
      @range = zone.local(from.year, from.month, from.day)...zone.local((to + 1).year, (to + 1).month, (to + 1).day)
    end

    def routes
      company.delivery_routes.where(scheduled_date: from..to).where.not(status: "cancelled")
    end

    def stops
      company.stops.where(scheduled_date: from..to).where.not(status: "skipped")
        .where(delivery_route_id: nil).or(company.stops.where(scheduled_date: from..to)
          .where.not(status: "skipped").where(delivery_route_id: routes.select(:id)))
    end

    def closed
      stops.where(status: CLOSED_STATUSES)
    end

    def planned
      stops.where.not(id: spontaneous_operations.where.not(stop_id: nil).select(:stop_id))
    end

    def spontaneous_operations
      company.sync_operations.where(action: "create_sale", status: "applied")
    end

    def operations
      company.sync_operations.where("COALESCE(client_recorded_at, processed_at, created_at) >= ? AND COALESCE(client_recorded_at, processed_at, created_at) < ?", range.begin, range.end)
    end

    def unresolved_operations
      operations.where(status: %w[conflict rejected], resolved_at: nil)
    end

    def sales
      company.water_account_entries.where(stop_id: closed.select(:id), kind: %w[sale adjustment reversal])
    end

    def payments
      company.water_payments.where(received_at: range).where.not(status: "rejected")
    end

    def confirmed_payments
      payments.where(status: "confirmed")
    end

    def lines
      company.stop_product_lines.where(stop_id: closed.select(:id), operational: true).where("delivered_quantity > 0")
    end

    def opportunities
      scope = company.commercial_opportunities.where(status: "pending").where("generated_at < ?", range.end)
        .joins(:customer).where(customers: { active: true })
      company.commercial_suggestions_enabled? ? scope : scope.none
    end

    def reconciliations
      company.route_reconciliations.where(delivery_route_id: routes.select(:id))
    end

    def differences
      scope = reconciliations.where.not(difference: 0)
      return scope if company.load_control_mode == "off"

      scope.or(reconciliations.where("load_snapshot->'differences' IS NOT NULL AND load_snapshot->'differences' NOT IN ('[]'::jsonb, '{}'::jsonb, 'null'::jsonb)"))
    end

    def unreconciled_routes
      worked = company.stops.where(delivery_route_id: routes.select(:id)).select(:delivery_route_id)
      paid = company.water_payments.where(delivery_route_id: routes.select(:id)).select(:delivery_route_id)
      routes.where(status: "completed").where(id: worked).or(routes.where(status: "completed").where(id: paid))
        .where.not(id: reconciliations.select(:delivery_route_id))
    end

    def debt_balances_at(cutoff, date)
      known_ids = company.customers.where(water_account_opening_known: true).select(:id)
      company.water_account_entries.where(customer_id: known_ids)
        .joins("LEFT JOIN water_payments report_payments ON report_payments.id = water_account_entries.payment_id")
        .joins("LEFT JOIN stops report_stops ON report_stops.id = water_account_entries.stop_id")
        .where("(water_account_entries.payment_id IS NOT NULL AND report_payments.received_at < :cutoff) OR " \
          "(water_account_entries.payment_id IS NULL AND water_account_entries.stop_id IS NOT NULL AND report_stops.scheduled_date < :date) OR " \
          "(water_account_entries.payment_id IS NULL AND water_account_entries.stop_id IS NULL AND water_account_entries.created_at < :cutoff)", cutoff: cutoff, date: date)
        .group(:customer_id).sum(:amount)
    end

    def end_balances
      @end_balances ||= debt_balances_at(range.end, to + 1.day)
    end

    def start_balances
      @start_balances ||= debt_balances_at(range.begin, from)
    end
  end
end
