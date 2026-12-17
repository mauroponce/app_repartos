module Routing
  # Heurística Cluster-First (respetando repartidor habitual, ausencias/coberturas, zona y capacidad opcional)
  # + Route-Second (Haversine AMBA + ventanas horarias + 2-opt).
  class ClusterPlanner
    def initialize(company:, scheduled_date:)
      @company = company
      @date = scheduled_date
    end

    def call
      unassigned = @company.stops.for_date(@date).unassigned.includes(customer: [ :locality, :usual_driver ]).to_a
      return [] if unassigned.empty?

      absences_by_driver = @company.driver_absences.covering_date(@date).index_by(&:driver_id)
      available_drivers = @company.active_drivers.includes(:usual_vehicle).reject do |d|
        absences_by_driver.key?(d.id) || !d.works_on?(@date)
      end

      return [] if available_drivers.empty?

      # Paso 1: Precargar rutas borrador existentes del día y agrupar paradas por repartidor habitual
      @existing_draft_routes_by_driver = @company.delivery_routes
        .for_date(@date)
        .where(status: "draft")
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

      # Paso 2: Asignar paradas sin repartidor habitual (cluster geográfico por cercanía a buckets o localidad)
      assign_floating_stops!(floating_stops, buckets, available_drivers)

      # Paso 3: Crear/actualizar rutas borrador respetando capacidad opcional y optimizar cada ruta (2-opt)
      created_routes = []
      ActiveRecord::Base.transaction do
        buckets.each do |driver, driver_stops|
          next if driver_stops.empty?

          vehicle = @company.use_vehicles? ? usable_vehicle_for(driver) : nil
          existing_route = (@existing_draft_routes_by_driver[driver.id] || []).first
          chunks = split_by_capacity(driver_stops, vehicle, existing_route: existing_route)

          chunks.each_with_index do |chunk, idx|
            route = find_or_create_draft_route(driver, vehicle, idx, chunk)
            Stop.where(id: chunk.map(&:id)).update_all(delivery_route_id: route.id)
            RouteEstimator.new(route).call(optimize: true)
            created_routes << route
          end
        end
      end

      created_routes
    end

    private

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
      (@existing_draft_routes_by_driver[driver.id] || []).flat_map do |route|
        route.stops.reject { |s| s.status == "skipped" }
      end
    end

    def capacity_penalty_for(driver, existing_stops, cluster_pkgs, cluster_kg)
      vehicle = @company.use_vehicles? ? usable_vehicle_for(driver) : nil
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

    def usable_vehicle_for(driver)
      v = driver.usual_vehicle
      return v if v&.status == "active"
      nil
    end

    def capacity_enforced?(vehicle)
      return false unless @company.enforce_capacity? && vehicle.present?

      vehicle.capacity_packages.present? || vehicle.capacity_weight_kg.present?
    end

    def route_load(route)
      active_stops = route.stops.reject { |s| s.status == "skipped" }
      [
        active_stops.sum { |s| s.packages_count.to_i },
        active_stops.sum { |s| s.weight_kg.to_f }
      ]
    end

    def route_has_capacity_for?(route, vehicle, chunk)
      return true unless capacity_enforced?(vehicle)

      used_pkgs, used_kg = route_load(route)
      return true if used_pkgs.zero? && used_kg.zero?

      chunk_pkgs = chunk.sum { |s| s.packages_count.to_i }
      chunk_kg = chunk.sum { |s| s.weight_kg.to_f }
      max_pkgs = vehicle.capacity_packages
      max_kg = vehicle.capacity_weight_kg&.to_f

      return false if max_pkgs.present? && (used_pkgs + chunk_pkgs > max_pkgs)
      return false if max_kg.present? && (used_kg + chunk_kg > max_kg)

      true
    end

    def split_by_capacity(stops, vehicle, existing_route: nil)
      return [ stops ] unless capacity_enforced?(vehicle)

      max_pkgs = vehicle.capacity_packages
      max_kg = vehicle.capacity_weight_kg&.to_f

      chunks = []
      current = []
      cur_pkgs, cur_kg = existing_route ? route_load(existing_route) : [ 0, 0.0 ]

      stops.each do |stop|
        sp = stop.packages_count.to_i
        sk = stop.weight_kg.to_f
        over_pkgs = max_pkgs.present? && (cur_pkgs + sp > max_pkgs)
        over_kg = max_kg.present? && (cur_kg + sk > max_kg)

        if (current.any? || (existing_route && chunks.empty? && cur_pkgs + cur_kg > 0)) && (over_pkgs || over_kg)
          chunks << current if current.any?
          current = []
          cur_pkgs = 0
          cur_kg = 0.0
        end

        current << stop
        cur_pkgs += sp
        cur_kg += sk
      end

      chunks << current if current.any?
      chunks
    end

    def find_or_create_draft_route(driver, vehicle, chunk_index, chunk = [])
      existing_routes = (@existing_draft_routes_by_driver[driver.id] ||= [])
      if chunk_index.zero? && existing_routes.any?
        existing = existing_routes.first
        return existing if route_has_capacity_for?(existing, vehicle, chunk)
      end

      route_number = existing_routes.size + 1
      departure = driver.shift_for(@date)&.dig("start").presence || @company.default_departure_time
      route = @company.delivery_routes.create!(
        scheduled_date: @date,
        driver: driver,
        vehicle: vehicle,
        name: route_number == 1 ? nil : "#{driver.name} · Vuelta #{route_number}",
        status: "draft",
        departure_time: departure,
        origin_type: @company.depot_coordinates ? "depot" : "first_stop",
        return_to_depot: @company.depot_coordinates.present? && @company.return_to_depot?
      )
      existing_routes << route
      route
    end
  end
end
