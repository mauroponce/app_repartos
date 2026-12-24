module Planning
  # Garantiza una única ruta editable por repartidor y fecha, unificando paradas si existieran duplicadas.
  class ConsolidateDriverRoutes
    def initialize(company:, scheduled_date:, driver: nil)
      @company = company
      @date = scheduled_date
      @driver = driver
    end

    def call
      scope = @company.delivery_routes
        .for_date(@date)
        .where(status: %w[draft published])
        .where.not(driver_id: nil)
      scope = scope.where(driver_id: @driver.id) if @driver
      editable_routes = scope
        .includes(:driver, :stops)
        .order(:id)
        .to_a

      grouped = editable_routes.group_by(&:driver_id)
      consolidated = false

      ActiveRecord::Base.transaction do
        grouped.each_value do |routes|
          next if routes.size <= 1

          stop_ids = routes.flat_map { |route| route.stops.map(&:id) }.uniq.sort
          @company.stops.where(id: stop_ids).order(:id).each(&:lock!)
          routes.sort_by(&:id).each(&:lock!)
          next unless routes.all?(&:editable?)
          next unless routes.flat_map { |route| route.stops.pluck(:id) }.uniq.sort == stop_ids

          primary = routes.find { |r| r.status == "published" } || routes.find { |r| r.vehicle_id.present? } || routes.first
          extras = routes - [ primary ]
          next if routes.any? { |route| route.stops.any?(&:closed?) }

          driver = primary.driver
          if primary.vehicle_id.nil? && @company.use_vehicles? && driver&.usual_vehicle&.status == "active"
            primary.vehicle_id = driver.usual_vehicle_id
          end
          primary.name = nil if primary.name.to_s.include?("Vuelta ")
          primary.save! if primary.changed?

          next_pos = (primary.stops.maximum(:position) || 0) + 1
          extras.each do |extra|
            extra.stops.sort_by { |s| [ s.position, s.id ] }.each do |stop|
              stop.update!(delivery_route_id: primary.id, position: next_pos)
              next_pos += 1
            end
            extra.reload.destroy!
          end

          primary.reload.recalculate_estimates!
          consolidated = true
        end
      end

      consolidated
    end
  end
end
