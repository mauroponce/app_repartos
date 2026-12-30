module Planning
  class VisitDefaults
    attr_reader :company, :customer, :date, :preferred_target

    def initialize(company:, customer:, date:, preferred_target: nil)
      @company, @customer, @date, @preferred_target = company, customer, date, preferred_target
    end

    def schedule
      return unless customer && date

      customer.customer_schedules.active.for_weekday(date.cwday).find_each.find { |entry| entry.occurs_on?(date) }
    end

    def time_source
      schedule || customer
    end

    def time_mode
      source = time_source
      (source.is_a?(CustomerSchedule) ? source.effective_time_window_mode : source&.time_window_mode).presence || "any"
    end

    def time_label
      source = time_source
      return "En cualquier horario" unless source

      source.is_a?(CustomerSchedule) ? source.effective_schedule_time_label : source.effective_time_window_label
    end

    def time_values
      source = time_source
      return {} unless source

      if source.is_a?(CustomerSchedule)
        { preferred_time: source.effective_preferred_time, window_start: source.effective_window_start, window_end: source.effective_window_end }
      else
        { preferred_time: source.preferred_time, window_start: source.window_start, window_end: source.window_end }
      end
    end

    def targets
      return [] unless date

      absences = company.driver_absences.covering_date(date).index_by(&:driver_id)
      routes = company.delivery_routes.for_date(date).active.includes(:driver).order(:id).to_a
      eligible = ->(driver) { driver&.active? && driver.works_on?(date) && !absences.key?(driver.id) }
      options = routes.select { |route| (route.editable? || route.status == "in_progress") && (route.driver.nil? || eligible.call(route.driver)) }
        .map { |route| [ route.driver&.name || route.display_name, "route:#{route.id}" ] }
      routed_ids = routes.filter_map(&:driver_id)
      options.concat(company.active_drivers.order(:name).reject { |driver| routed_ids.include?(driver.id) || !eligible.call(driver) }
        .map { |driver| [ driver.name, "driver:#{driver.id}" ] })
      options
    end

    def suggested_target
      options = targets
      return preferred_target if options.any? { |_, value| value == preferred_target }

      usual = schedule&.effective_usual_driver || customer&.usual_driver
      return unless usual

      absence = company.driver_absences.covering_date(date).find_by(driver_id: usual.id)
      driver = absence ? absence.replacement_driver : usual
      return unless driver&.active? && driver.works_on?(date)

      route_ids = company.delivery_routes.for_date(date).active.where(driver_id: driver.id).pluck(:id)
      route_option = options.find { |_, value| value.start_with?("route:") && route_ids.include?(value.delete_prefix("route:").to_i) }
      route_option&.last || options.find { |_, value| value == "driver:#{driver.id}" }&.last
    end

    def usual_target?(target)
      usual = schedule&.effective_usual_driver || customer&.usual_driver
      return false unless target.present? && usual

      driver_id = if target.start_with?("route:")
        company.delivery_routes.find_by(id: target.delete_prefix("route:"))&.driver_id
      elsif target.start_with?("driver:")
        target.delete_prefix("driver:").to_i
      end
      driver_id == usual.id
    end
  end
end
