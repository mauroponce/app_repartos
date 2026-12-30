module Planning
  class MaterializeDayStops
    def initialize(company:, scheduled_date:, schedule_ids: nil)
      @company = company
      @date = scheduled_date
      @schedule_ids = schedule_ids
    end

    def call
      @company.with_lock("FOR NO KEY UPDATE") { materialize }
    end

    private

    def materialize
      schedules = @company.customer_schedules
        .active
        .for_weekday(@date.cwday)
        .joins(:customer)
        .where(customers: { active: true })
        .where("NOT EXISTS (SELECT 1 FROM stops WHERE stops.company_id = ? AND stops.scheduled_date = ? AND stops.customer_schedule_id = customer_schedules.id)",
          @company.id, @date)
        .includes(customer: :customer_products)
      schedules = schedules.where(id: @schedule_ids) if @schedule_ids
      schedules = schedules.lock if @company.water_delivery?

      historical_products = @company.water_delivery? && !@company.water_catalog_only? ? @company.products.where(historical_key: Product::HISTORICAL_KEYS).index_by(&:historical_key) : {}
      current_sizes = @company.water_catalog_only? ? [] : [ 20, 12 ].select do |size|
        product = historical_products["water_#{size}l"]
        @company.water_sizes.include?(size) && (!@company.water_delivery? || product && product.deleted_at.nil?)
      end
      created_stops = []
      schedules.each do |schedule|
        next unless schedule.occurs_on?(@date)

        customer = schedule.customer
        price_20l = @company.water_catalog_only? || !current_sizes.include?(20) ? nil : (@company.water_delivery? ? CustomerProducts::PriceResolver.historical(customer: customer, size: 20, products: historical_products) : @company.water_price_20l)
        price_12l = @company.water_catalog_only? || !current_sizes.include?(12) ? nil : (@company.water_delivery? ? CustomerProducts::PriceResolver.historical(customer: customer, size: 12, products: historical_products) : @company.water_price_12l)
        stop = nil
        Stop.transaction(requires_new: true) do
          stop = @company.stops.create!(
            scheduled_date: @date,
            customer: customer,
            customer_schedule: schedule,
            water_schedule_snapshot: @company.water_delivery?,
            water_usual_driver_id: @company.water_delivery? ? schedule.effective_usual_driver&.id : nil,
            water_usual_order: @company.water_delivery? ? schedule.usual_order : nil,
            status: "pending",
            packages_count: @company.water_delivery? ? nil : customer.default_packages_count,
            weight_kg: @company.water_delivery? ? nil : customer.default_weight_kg,
            water_plan_source: @company.water_delivery? ? "automatic" : "manual",
            water_planned_20l: current_sizes.include?(20) ? customer.water_usual_20l : 0,
            water_planned_12l: current_sizes.include?(12) ? customer.water_usual_12l : 0,
            water_unit_price_20l: price_20l,
            water_unit_price_12l: price_12l,
            amount_to_collect: @company.water_catalog_only? ? nil : @company.water_enabled? ?
              ((current_sizes.include?(20) ? customer.water_usual_20l : 0) * price_20l.to_d +
               (current_sizes.include?(12) ? customer.water_usual_12l : 0) * price_12l.to_d) : nil,
            notes: customer.notes,
            time_window_mode: schedule.effective_time_window_mode,
            preferred_time: schedule.effective_preferred_time,
            window_start: schedule.effective_window_start,
            window_end: schedule.effective_window_end
          )
          StopProductLines::PrepareAdditional.call(stop)
        end
        created_stops << stop
      rescue ActiveRecord::RecordNotUnique
        raise unless @company.stops.for_date(@date).exists?(customer_schedule_id: schedule.id)
        next
      end

      if created_stops.any?
        Routing::ClusterPlanner.new(
          company: @company,
          scheduled_date: @date,
          stops: created_stops,
          assign_floating: false
        ).call
      end

      created_stops.size
    end
  end
end
