module Routing
  # Heurística Cluster-First (respetando repartidor habitual, ausencias/coberturas y capacidad opcional)
  # + Route-Second (Haversine AMBA + ventanas horarias + 2-opt).
  class ClusterPlanner
    def initialize(company:, scheduled_date:, stops: nil, assign_floating: true, include_manual: false)
      @company = company
      @date = scheduled_date
      @target_stops = stops
      @assign_floating = assign_floating
      @include_manual = include_manual
    end

    def call
      if @company.water_delivery?
        return WaterSchedulePlanner.new(company: @company, scheduled_date: @date, stops: @target_stops,
          include_manual: @include_manual).call
      end

      return [] if @target_stops && @target_stops.empty?

      @company.with_lock("FOR NO KEY UPDATE") { plan }
    end

    private

    def plan
      unassigned = if @target_stops
        @company.stops
          .where(id: Array(@target_stops).map(&:id), scheduled_date: @date)
          .unassigned
          .includes(customer: [ :locality, :usual_driver ])
          .to_a
      else
        @company.stops.for_date(@date).unassigned.includes(customer: [ :locality, :usual_driver ]).to_a
      end
      unassigned.reject!(&:assignment_locked?) unless @include_manual
      return [] if unassigned.empty?

      absences_by_driver = @company.driver_absences.covering_date(@date).index_by(&:driver_id)
      available_drivers = @company.active_drivers.includes(:usual_vehicle).reject do |d|
        absences_by_driver.key?(d.id) || !d.works_on?(@date)
      end

      return [] if available_drivers.empty?

      # Paso 1: Precargar rutas editables existentes del día y agrupar paradas por repartidor habitual
      @existing_editable_routes_by_driver = @company.delivery_routes
        .for_date(@date)
        .active
        .includes(:stops)
        .order(:id)
        .group_by(&:driver_id)

      buckets = Hash.new { |h, k| h[k] = [] }
      floating_stops = []

      unassigned.each do |stop|
        usual_id = stop.customer.usual_driver_id
        if usual_id.present?
          target_driver = resolve_driver(usual_id, absences_by_driver, available_drivers)
          if target_driver
            buckets[target_driver] << stop
          else
            floating_stops << stop
          end
        else
          floating_stops << stop
        end
      end

      available_drivers.select! do |driver|
        routes = @existing_editable_routes_by_driver[driver.id] || []
        routes.size <= 1 && routes.all? { |route| route.editable? || route.status == "in_progress" }
      end
      return [] if available_drivers.empty?
      buckets.select! { |driver, _| available_drivers.include?(driver) }

      # Paso 2: Asignar paradas sin repartidor habitual (cluster geográfico por cercanía a buckets o localidad)
      assign_floating_stops!(floating_stops, buckets, available_drivers) if @assign_floating

      # Paso 3: Asignar paradas a la ruta única del repartidor en el día y optimizar orden (2-opt)
      created_routes = []
      ActiveRecord::Base.transaction do
        buckets.each do |driver, driver_stops|
          next if driver_stops.empty?

          route = find_or_create_driver_route(driver)
          initial = route.stops.empty?
          if initial
            Stop.where(id: driver_stops.map(&:id)).update_all(delivery_route_id: route.id)
            RouteEstimator.new(route).call(optimize: true)
          else
            InsertPendingStops.new(route, driver_stops).call
          end
          created_routes << route
        end
      end

      created_routes
    end

    def resolve_driver(driver_id, absences_by_driver, available_drivers)
      absence = absences_by_driver[driver_id]
      effective_id = absence ? absence.replacement_driver_id : driver_id
      return nil if effective_id.blank?
      available_drivers.find { |d| d.id == effective_id }
    end

    def assign_floating_stops!(floating_stops, buckets, available_drivers)
      return if floating_stops.empty?

      # Agrupamos por localidad para mantener clientes cercanos juntos
      grouped_by_locality = floating_stops.group_by { |s| s.customer.locality_id }

      grouped_by_locality.each_value do |loc_stops|
        centroid = compute_centroid(loc_stops)
        target_driver = pick_best_driver_for_cluster(centroid, buckets, available_drivers, loc_stops)
        buckets[target_driver].concat(loc_stops)
      end
    end

    def pick_best_driver_for_cluster(cluster_centroid, buckets, available_drivers, cluster_stops = [])
      cluster_pkgs = cluster_stops.sum { |s| s.packages_count.to_i }
      cluster_kg = cluster_stops.sum { |s| s.weight_kg.to_f }

      # Si hay drivers con paradas ya asignadas, elegimos el de centroide más cercano (penalizando sobrecarga y exceso de capacidad)
      scored = available_drivers.map do |driver|
        existing = buckets[driver] + existing_draft_stops_for(driver)
        base_score = if existing.any? && cluster_centroid
          driver_centroid = compute_centroid(existing)
          dist = DistanceCalculator.haversine_km(driver_centroid, cluster_centroid) || 10.0
          dist + (existing.size * 0.4)
        else
          # Balancear hacia Repartidores aún vacíos si no hay afinidad cercana
          existing.size * 2.0
        end

        cap_penalty = capacity_penalty_for(driver, existing, cluster_pkgs, cluster_kg)
        [ base_score + cap_penalty, driver ]
      end

      scored.min_by(&:first).last
    end

    def existing_draft_stops_for(driver)
      (@existing_editable_routes_by_driver[driver.id] || []).flat_map do |route|
        route.stops.reject { |s| s.status == "skipped" }
      end
    end

    def capacity_penalty_for(driver, existing_stops, cluster_pkgs, cluster_kg)
      vehicle = @existing_editable_routes_by_driver[driver.id]&.first&.vehicle || driver.usual_vehicle
      return 0.0 unless vehicle

      max_pkgs = vehicle.capacity_packages
      max_kg = vehicle.capacity_weight_kg&.to_f
      return 0.0 if max_pkgs.blank? && max_kg.blank?

      used_pkgs = existing_stops.sum { |s| s.packages_count.to_i }
      used_kg = existing_stops.sum { |s| s.weight_kg.to_f }
      projected_pkgs = used_pkgs + cluster_pkgs
      projected_kg = used_kg + cluster_kg

      penalty = 0.0
      if max_pkgs.present? && max_pkgs.positive?
        ratio = projected_pkgs.to_f / max_pkgs
        penalty += ratio > 1.0 ? 1000.0 + ((ratio - 1.0) * 100.0) : ratio * 2.0
      end

      if max_kg.present? && max_kg.positive?
        ratio = projected_kg / max_kg
        penalty += ratio > 1.0 ? 1000.0 + ((ratio - 1.0) * 100.0) : ratio * 2.0
      end

      penalty
    end

    def compute_centroid(stops)
      coords = stops.filter_map(&:coordinates)
      return nil if coords.empty?

      lat = coords.sum(&:first) / coords.size.to_f
      lon = coords.sum(&:last) / coords.size.to_f
      [ lat, lon ]
    end

    def find_or_create_driver_route(driver)
      existing_routes = (@existing_editable_routes_by_driver[driver.id] ||= [])
      return existing_routes.first if existing_routes.any?

      departure = driver.shift_for(@date)&.dig("start").presence || @company.default_departure_time
      route = @company.delivery_routes.create!(
        scheduled_date: @date,
        driver: driver,
        name: nil,
        status: "draft",
        departure_time: departure,
        origin_type: @company.routing_depot_coordinates ? "depot" : "first_stop",
        return_to_depot: @company.routing_depot_coordinates.present? && @company.return_to_depot?
      )
      existing_routes << route
      route
    end
  end
end
