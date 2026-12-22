module Planning
  class MaterializeDayStops
    def initialize(company:, scheduled_date:)
      @company = company
      @date = scheduled_date
    end

    def call
      schedules = @company.customer_schedules
        .active
        .for_weekday(@date.cwday)
        .joins(:customer)
        .where(customers: { active: true })
        .includes(:customer)

      existing_schedule_ids = @company.stops
        .for_date(@date)
        .where.not(customer_schedule_id: nil)
        .pluck(:customer_schedule_id)
        .to_set

      created_stops = []
      schedules.each do |schedule|
        next if existing_schedule_ids.include?(schedule.id)
        next unless schedule.occurs_on?(@date)

        customer = schedule.customer
        created_stops << @company.stops.create!(
          scheduled_date: @date,
          customer: customer,
          customer_schedule: schedule,
          status: "pending",
          packages_count: customer.default_packages_count,
          weight_kg: customer.default_weight_kg,
          water_planned_20l: @company.water_enabled? ? customer.water_usual_20l : 0,
          water_planned_12l: @company.water_enabled? ? customer.water_usual_12l : 0,
          water_unit_price_20l: @company.water_enabled? ? @company.water_price_20l : nil,
          water_unit_price_12l: @company.water_enabled? ? @company.water_price_12l : nil,
          amount_to_collect: @company.water_enabled? ? (customer.water_usual_20l * @company.water_price_20l.to_d + customer.water_usual_12l * @company.water_price_12l.to_d) : nil,
          notes: customer.notes,
          time_window_mode: schedule.effective_time_window_mode,
          preferred_time: schedule.effective_preferred_time,
          window_start: schedule.effective_window_start,
          window_end: schedule.effective_window_end
        )
      rescue ActiveRecord::RecordNotUnique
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
