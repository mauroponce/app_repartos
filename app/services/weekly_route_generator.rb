class WeeklyRouteGenerator
  def self.call(company:, date:)
    date = Date.iso8601(date.to_s)
    DeliveryOrderGenerator.call(company: company, date: date, return_orders: false)
    company.with_lock do
      templates = company.weekly_route_templates.applicable_on(date).includes(:driver, :vehicle, weekly_route_members: :delivery_schedule).order(:id)
      skipped = company.weekly_route_exceptions.where(scheduled_date: date, kind: "skip").pluck(:series_key).to_set
      stopped = company.weekly_route_exceptions.where(kind: "stop", scheduled_date: ..date).pluck(:series_key).to_set
      templates.each do |template|
        next unless RecurrenceRules.template_applicable?(template, date,
          skipped: skipped.include?(template.series_key), stopped_from: stopped.include?(template.series_key) ? date : nil)
        next if company.delivery_runs.exists?(generation_key: template.generation_key_for(date))
        # The first manually prepared occurrence retains its UUID generation key.
        next if company.delivery_runs.joins(:weekly_route_template).where(scheduled_date: date,
          weekly_route_templates: { series_key: template.series_key }).exists?

        schedule_ids = template.weekly_route_members.map(&:delivery_schedule_id)
        applicable = company.delivery_schedules.applicable_on(date).where(id: schedule_ids).joins(:customer).merge(Customer.active).pluck(:id).to_set
        next if applicable.empty?

        orders_by_schedule = company.delivery_orders.pending.where(scheduled_date: date, delivery_schedule_id: applicable.to_a).index_by(&:delivery_schedule_id)
        members = template.weekly_route_members.select { |member| applicable.include?(member.delivery_schedule_id) }
        orders = members.filter_map { |member| orders_by_schedule[member.delivery_schedule_id] }
        next if orders.empty?
        available = orders.select { |order| order.visit_id.nil? }
        next if available.empty?

        driver = template.driver if template.driver&.active?
        vehicle = template.vehicle if template.vehicle&.active?
        warnings = []
        warnings << "El repartidor habitual ya no está activo. Elegí otro antes de publicar." if template.driver && !driver
        warnings << "El vehículo habitual ya no está activo." if template.vehicle && !vehicle
        occupied = orders - available
        warnings << "#{occupied.size} obligación(es) ya pertenecen a otra vuelta; resolvé el conflicto." if occupied.any?
        run = company.delivery_runs.create!(generation_key: template.generation_key_for(date), weekly_route_template: template,
          weekly_route_auto: true, weekly_route_warning: warnings.presence&.join(" "), scheduled_date: date,
          name: template.name_auto? ? DeliveryRun.automatic_name(driver: driver, date: date) : template.name,
          name_auto: template.name_auto?, status: :draft, driver: driver, vehicle: vehicle,
          planning_departure: template.planning_departure, routing_origin: template.routing_origin,
          routing_return_to_depot: template.routing_return_to_depot)
        DeliveryRunPlanner.call(company: company, delivery_run: run, order_ids: available.map(&:id))
      end
    end
  end
end
