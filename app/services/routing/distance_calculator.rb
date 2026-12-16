module Routing
  class DistanceCalculator
    EARTH_RADIUS_KM = 6371.0
    RAD_PER_DEG = Math::PI / 180.0
    FALLBACK_DISTANCE_KM = 3.5
    FALLBACK_MINUTES = 15.0
    DEFAULT_STREET_FACTOR = 1.30
    DEFAULT_AVG_SPEED_KMH = 25.0

    def self.default_street_factor
      if defined?(Rutahoy::Config) && Rutahoy::Config.respond_to?(:amba_street_factor) && Rutahoy::Config.amba_street_factor.present?
        Rutahoy::Config.amba_street_factor.to_f
      else
        DEFAULT_STREET_FACTOR
      end
    end

    def self.default_avg_speed_kmh
      if defined?(Rutahoy::Config) && Rutahoy::Config.respond_to?(:amba_avg_speed_kmh) && Rutahoy::Config.amba_avg_speed_kmh.present?
        Rutahoy::Config.amba_avg_speed_kmh.to_f
      else
        DEFAULT_AVG_SPEED_KMH
      end
    end

    def self.haversine_km(coord_a, coord_b)
      return nil unless valid_coord?(coord_a) && valid_coord?(coord_b)

      lat1, lon1 = coord_a[0].to_f, coord_a[1].to_f
      lat2, lon2 = coord_b[0].to_f, coord_b[1].to_f

      dlat = (lat2 - lat1) * RAD_PER_DEG
      dlon = (lon2 - lon1) * RAD_PER_DEG

      a = Math.sin(dlat / 2)**2 +
          Math.cos(lat1 * RAD_PER_DEG) * Math.cos(lat2 * RAD_PER_DEG) * Math.sin(dlon / 2)**2
      c = 2 * Math.atan2(Math.sqrt(a), Math.sqrt(1 - a))
      EARTH_RADIUS_KM * c
    end

    def self.street_distance_km(coord_a, coord_b, street_factor: nil)
      straight = haversine_km(coord_a, coord_b)
      return FALLBACK_DISTANCE_KM if straight.nil?

      factor = (street_factor.presence || default_street_factor).to_f
      straight * factor
    end

    def self.travel_minutes(coord_a, coord_b, street_factor: nil, avg_speed_kmh: nil)
      return FALLBACK_MINUTES unless valid_coord?(coord_a) && valid_coord?(coord_b)

      km = street_distance_km(coord_a, coord_b, street_factor: street_factor)
      speed = [ (avg_speed_kmh.presence || default_avg_speed_kmh).to_f, 5.0 ].max
      (km / speed) * 60.0
    end

    def self.valid_coord?(coord)
      coord.is_a?(Array) && coord.size >= 2 && coord[0].present? && coord[1].present?
    end
  end
end
