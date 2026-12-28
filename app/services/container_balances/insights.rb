module ContainerBalances
  class Insights
    def initialize(company:, from: nil, to: nil)
      @company, @from, @to = company, from, to
    end

    def call
      return {} unless @company.water_delivery?
      balances = @company.customer_container_balances
      known = balances.where(opening_known: true).where("quantity > 0")
      names = @company.returnable_container_types.pluck(:id, :name).to_h
      per_type = known.group(:returnable_container_type_id).sum(:quantity).map do |id, quantity|
        { id: id, name: names.fetch(id), quantity: quantity }
      end.sort_by { |entry| entry[:name] }
      { per_type: per_type, known_customers: @company.customers.where(id: known.select(:customer_id)).count,
        unknown_customers: unknown_scope.count,
        review_customers: @company.customers.where(id: balances.where(needs_review: true).select(:customer_id)).count,
        recover_customers: recover_scope.count, increase_customers: increase_scope.count }
    end

    def scope_for(kind, type_id: nil)
      balances = @company.customer_container_balances
      balances = balances.where(returnable_container_type_id: type_id) if type_id
      case kind
      when "known" then @company.customers.where(id: balances.where(opening_known: true).where("quantity > 0").select(:customer_id))
      when "unknown" then unknown_scope(type_id)
      when "review" then @company.customers.where(id: balances.where(needs_review: true).select(:customer_id))
      when "recover" then recover_scope
      when "increase" then increase_scope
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

    def recover_scope
      known = @company.customer_container_balances.where(opening_known: true).where("quantity > 0")
      lapsed = @company.commercial_opportunities.visible.where(kind: "lapsed").select(:customer_id)
      @company.customers.where(id: known.select(:customer_id))
        .where("customers.active = FALSE OR customers.id IN (#{lapsed.to_sql})")
    end

    def increase_scope
      return @company.customers.none unless @from && @to
      zone = @company.time_zone
      beginning = @from.in_time_zone(zone).beginning_of_day.utc
      ending = @to.in_time_zone(zone).end_of_day.utc
      increases = @company.water_container_movements.where(kind: %w[closure correction], created_at: beginning..ending)
        .group(:customer_id).having("SUM(delta) >= 3").select(:customer_id)
      known = @company.customer_container_balances.where(opening_known: true).where("quantity > 0").select(:customer_id)
      @company.customers.where(id: known).where(id: increases)
    end
  end
end
