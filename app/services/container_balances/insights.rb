module ContainerBalances
  class Insights
    def initialize(company:, from: nil, to: nil)
      @company, @from, @to = company, from, to
    end

    def call
      return {} unless @company.water_delivery?
      balances = @company.customer_container_balances
      known = balances.where(opening_known: true, needs_review: false).where("quantity > 0")
      names = @company.returnable_container_types.pluck(:id, :name).to_h
      per_type = known.group(:returnable_container_type_id).sum(:quantity).map do |id, quantity|
        { id: id, name: names.fetch(id), quantity: quantity }
      end.sort_by { |entry| entry[:name] }
      { per_type: per_type, known_customers: @company.customers.where(id: known.select(:customer_id)).count,
        unknown_customers: unknown_scope.count,
        review_customers: @company.customers.where(id: balances.where(needs_review: true).select(:customer_id)).count,
        reconcile_customers: reconciliation_scope.count,
        recover_customers: recover_scope.count, increase_customers: increase_scope.count }
    end

    def scope_for(kind, type_id: nil)
      balances = @company.customer_container_balances
      balances = balances.where(returnable_container_type_id: type_id) if type_id
      case kind
      when "known" then @company.customers.where(id: balances.where(opening_known: true, needs_review: false).where("quantity > 0").select(:customer_id))
      when "unknown" then unknown_scope(type_id)
      when "review" then @company.customers.where(id: balances.where(needs_review: true).select(:customer_id))
      when "reconcile" then reconciliation_scope(type_id)
      when "recover" then recover_scope(type_id)
      when "increase" then increase_scope(type_id)
      else @company.customers
      end
    end

    private

    def unknown_scope(type_id = nil)
      types = @company.returnable_container_types
      types = if type_id
        types.where(id: type_id)
      else
        types.where(id: @company.products.where(active: true).where.not(returnable_container_type_id: nil)
          .select(:returnable_container_type_id))
      end
      @company.customers.where(<<~SQL)
        EXISTS (SELECT 1 FROM (#{types.select(:id).to_sql}) relevant_types
          WHERE NOT EXISTS (SELECT 1 FROM customer_container_balances balance
            WHERE balance.company_id = customers.company_id AND balance.customer_id = customers.id
              AND balance.returnable_container_type_id = relevant_types.id AND balance.opening_known = TRUE))
      SQL
    end

    def recover_scope(type_id = nil)
      balances = @company.customer_container_balances
      balances = balances.where(returnable_container_type_id: type_id) if type_id
      positive = balances.where(opening_known: true).where("quantity > 0").select(:customer_id)
      review = balances.where(needs_review: true).select(:customer_id)
      today = Time.current.in_time_zone(@company.time_zone).to_date
      purchases = @company.stop_product_lines.joins(:stop).where(operational: true)
        .where("stop_product_lines.delivered_quantity > 0 AND stops.scheduled_date <= ?", today)
        .group("stops.customer_id").select("stops.customer_id, MAX(stops.scheduled_date) AS last_purchase")
      lapsed = @company.customer_schedules.active.joins("LEFT JOIN (#{purchases.to_sql}) purchases ON purchases.customer_id = customer_schedules.customer_id")
        .where("purchases.last_purchase IS NOT NULL AND purchases.last_purchase < CASE WHEN customer_schedules.interval_weeks = 2 THEN CAST(? AS date) ELSE CAST(? AS date) END",
          today - 42.days, today - 21.days).select(:customer_id)
      @company.customers.where(id: review).or(@company.customers.where(id: positive)
        .where("customers.active = FALSE OR customers.id IN (#{lapsed.to_sql}) OR customers.id IN (#{increase_scope(type_id).select(:id).to_sql})"))
    end

    def reconciliation_scope(type_id = nil)
      movements = @company.water_container_movements.where(applied_to_balance: false)
      movements = movements.where(returnable_container_type_id: type_id) if type_id
      @company.customers.where(<<~SQL)
        EXISTS (SELECT 1 FROM (#{movements.select(:id, :customer_id, :returnable_container_type_id).to_sql}) pending
          JOIN customer_container_balances balances ON balances.company_id = customers.company_id
            AND balances.customer_id = pending.customer_id
            AND balances.returnable_container_type_id = pending.returnable_container_type_id
          WHERE pending.customer_id = customers.id AND pending.id > COALESCE(balances.last_physical_count_movement_id, 0))
      SQL
    end

    def increase_scope(type_id = nil)
      return @company.customers.none unless @from && @to
      increases = @company.water_container_movements.joins(:stop).where(kind: %w[closure correction],
        applied_to_balance: true, stops: { scheduled_date: @from..@to })
      increases = increases.where(returnable_container_type_id: type_id) if type_id
      increases = increases.group(:customer_id, :returnable_container_type_id).having("SUM(delta) >= 3")
        .select(:customer_id, :returnable_container_type_id)
      known = @company.customer_container_balances.where(opening_known: true, needs_review: false).where("quantity > 0")
      @company.customers.where(<<~SQL)
        EXISTS (SELECT 1 FROM (#{increases.to_sql}) increases
          JOIN customer_container_balances balances ON balances.company_id = customers.company_id
            AND balances.customer_id = increases.customer_id
            AND balances.returnable_container_type_id = increases.returnable_container_type_id
          WHERE increases.customer_id = customers.id AND balances.id IN (#{known.select(:id).to_sql}))
      SQL
    end
  end
end
