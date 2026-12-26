require "digest"

module CommercialOpportunities
  # Materializa señales de compras efectivas; la PWA y administración sólo leen el resultado.
  class Refresh
    LOOKBACK_DAYS = 365

    def initialize(company:, today: nil)
      @company = company
      @today = today || Time.current.in_time_zone(company.time_zone).to_date
    end

    def call
      return 0 unless @company.water_delivery? && @company.commercial_suggestions_enabled?

      @company.commercial_opportunities.visible.where.not(customer_id: @company.customers.active.select(:id))
        .update_all(status: "expired", updated_at: Time.current)
      count = 0
      @company.customers.active.in_batches(of: 500) do |batch|
        ids = batch.pluck(:id)
        visits = @company.stops.where(customer_id: ids, scheduled_date: (@today - LOOKBACK_DAYS)..@today)
          .where(status: %w[delivered partially_delivered no_purchase not_delivered rescheduled])
          .pluck(:customer_id, :id, :scheduled_date, :status).group_by(&:first)
        lines = @company.stop_product_lines.joins(:stop, :product)
          .where(stops: { customer_id: ids, scheduled_date: (@today - LOOKBACK_DAYS)..@today,
            status: %w[delivered partially_delivered no_purchase not_delivered rescheduled] })
          .where(operational: true).where("stop_product_lines.delivered_quantity > 0")
          .pluck("stops.customer_id", "stops.id", "stops.scheduled_date", "stop_product_lines.product_id",
            "stop_product_lines.product_name", "stop_product_lines.delivered_quantity", "products.active", "products.name")
          .group_by(&:first)
        upcoming = @company.stops.where(customer_id: ids, status: "pending", scheduled_date: @today..(@today + 14.days))
          .where("scheduled_date > :today OR delivery_route_id IS NULL", today: @today)
          .pluck(:customer_id).to_set
        seen = Hash.new { |hash, key| hash[key] = [] }
        ids.each do |id|
          suggestions = detect(visits.fetch(id, []), lines.fetch(id, []), upcoming.include?(id))
          suggestions.each do |suggestion|
            persist(id, suggestion)
            seen[id] << "#{id}:#{suggestion.fetch(:key)}:#{suggestion.fetch(:source_signature)}"
            count += 1
          end
        end
        current = @company.commercial_opportunities.where(customer_id: ids, status: %w[pending contacted])
        current.where.not(key: seen.values.flatten).update_all(status: "expired", updated_at: Time.current)
      end
      @company.commercial_opportunities.where(status: "expired").where("generated_at < ?", 1.year.ago).delete_all
      count
    end

    private

    def detect(visits, lines, upcoming)
      by_day = lines.group_by { |line| line[2] }
      dates = by_day.keys.sort
      return [] if dates.size < @company.commercial_min_purchases

      recent = dates.last(7)
      intervals = recent.each_cons(2).map { |left, right| (right - left).to_i }.reject(&:zero?).sort
      return [] if intervals.size < 3

      median = intervals[intervals.size / 2]
      # Una compra irregular o estacional no alcanza para sugerir reposición.
      return [] if median < 3 || median > 45 || intervals.max > median * 2.5

      last_date = dates.last
      days = (@today - last_date).to_i
      return [] if days > 180

      latest_stop = by_day.fetch(last_date).map { |line| line[1] }.max
      recent_no_sale_visits = visits.select { |visit| visit[2] > last_date && %w[no_purchase rescheduled].include?(visit[3]) }
      signature = Digest::SHA256.hexdigest([ latest_stop, recent.join(","), recent_no_sale_visits.map { |visit| "#{visit[1]}-#{visit[3]}" }.sort.join(","),
        lines.select { |line| recent.include?(line[2]) }.sort_by { |line| [ line[1], line[3] ] }
          .map { |line| "#{line[1]}-#{line[3]}-#{line[5]}" }.join(",") ].join(":"))
      no_buy = visits.count { |visit| visit[2] > last_date && visit[3] == "no_purchase" }
      rescheduled = visits.count { |visit| visit[2] > last_date && visit[3] == "rescheduled" }
      products = lines.group_by { |line| line[3] }.transform_values { |items| items.sort_by { |line| [ line[2], line[1] ] } }
      preferred = products.values.select { |items| items.last[6] }
        .max_by { |items| [ items.size, items.sum { |line| line[5] } ] }
      usual = preferred ? preferred.last(4).sum { |line| line[5] }.fdiv([ preferred.last(4).size, 1 ].max).round : nil
      product_id = preferred&.first&.[](3)
      product_name = preferred&.first&.[](7)
      result = []
      unless upcoming
        if days >= [ (median * 2.5).ceil, 21 ].max || no_buy >= 3
          result << entry("lapsed", nil, signature, latest_stop,
            "Podría necesitar contacto: hace #{days} días que no compra; solía comprar cada #{median} días#{no_buy.positive? ? " y tuvo #{no_buy} visitas sin compra" : ""}.",
            "Llamar para conocer si necesita reponer o programar una visita.", days, median)
        elsif days >= [ (median * @company.commercial_delay_multiplier.to_f).ceil, median + 2, 10 ].max
          result << entry("replenishment", product_id, signature, latest_stop,
            "Hace #{days} días que no compra; solía comprar cada #{median} días#{usual && product_name ? " #{usual} × #{product_name}" : ""}.",
            "Consultar si necesita reposición#{product_name ? " de #{product_name}" : ""}.", days, median)
        end
      end

      if dates.size >= 8
        prior = dates[-8, 4].sum { |date| by_day.fetch(date).sum { |line| line[5] } }.fdiv(4)
        latest = dates.last(4).sum { |date| by_day.fetch(date).sum { |line| line[5] } }.fdiv(4)
        if prior >= 2 && latest <= prior * 0.65 && days <= median * 2
          result << entry("decline", nil, signature, latest_stop,
            "En las últimas 4 compras llevó #{latest.round(1)} unidades por compra; antes llevaba #{prior.round(1)}.",
            "Consultar si cambió su consumo.", days, median)
        elsif prior >= 2 && latest >= prior * 1.35 && days <= median * 2 && product_id
          result << entry("extra_quantity", product_id, signature, latest_stop,
            "En las últimas 4 compras llevó #{latest.round(1)} unidades por compra; antes llevaba #{prior.round(1)}.",
            "Consultar si quiere mantener una cantidad mayor.", days, median)
        end
      end

      if !upcoming && days <= median * 2 && rescheduled >= 2
        result << entry("lapsed", nil, signature, latest_stop,
          "Tuvo #{rescheduled} reprogramaciones desde su última compra; podría necesitar seguimiento.",
          "Contactar para acordar una próxima entrega.", days, median) unless result.any? { |item| item[:kind] == "lapsed" }
      end
      products.each do |id, items|
        next unless items.last[6] && items.map { |item| item[2] }.uniq.size >= 2
        next unless dates.last(2).none? { |date| items.any? { |item| item[2] == date } }
        next if days > median * 2

        name = items.first[7]
        result << entry("former_product", id, signature, latest_stop,
          "Compraba #{name} y no lo incluyó en sus últimas 2 compras.",
          "Consultar si vuelve a necesitar #{name}.", days, median)
      end
      result
    end

    def entry(kind, product_id, signature, stop_id, explanation, action, days, interval)
      { key: "#{kind}:#{product_id || 'customer'}", kind: kind, product_id: product_id,
        source_signature: signature, source_stop_id: stop_id, explanation: explanation,
        suggested_action: action, details: { days_since_purchase: days, usual_interval_days: interval } }
    end

    def persist(customer_id, suggestion)
      key = "#{customer_id}:#{suggestion.fetch(:key)}:#{suggestion.fetch(:source_signature)}"
      opportunity = @company.commercial_opportunities.find_or_initialize_by(key: key)
      changed = opportunity.new_record? || opportunity.source_signature != suggestion[:source_signature]
      opportunity.assign_attributes(suggestion.except(:key).merge(customer_id: customer_id, generated_at: Time.current))
      if changed || opportunity.status == "expired"
        opportunity.assign_attributes(status: "pending", handled_by: nil, handled_at: nil, result_stop: nil, result_action: nil)
      end
      opportunity.save! if opportunity.changed?
    end
  end
end
