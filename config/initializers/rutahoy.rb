module Rutahoy
  module Config
    module_function

    def pmtiles_url
      raw = ENV["PMTILES_URL"].to_s.strip
      return nil if raw.blank?
      return nil if raw.include?("<") || raw.include?(">") || raw.include?("REEMPLAZAR_ID") || raw.include?("tu-dominio.com")

      raw
    end

    def protomaps_glyphs_url
      ENV["PROTOMAPS_GLYPHS_URL"].to_s.strip.presence ||
        "https://protomaps.github.io/basemaps-assets/fonts/{fontstack}/{range}.pbf"
    end

    def locationiq_api_key
      ENV["LOCATIONIQ_API_KEY"].to_s.strip.presence
    end

    def locationiq_rps
      rps = ENV.fetch("LOCATIONIQ_RPS", "2").to_f
      rps.positive? ? rps : 2.0
    end

    def gemini_api_key
      ENV["GEMINI_API_KEY"].to_s.strip.presence
    end

    def gemini_model
      ENV.fetch("GEMINI_MODEL", "gemini-3.5-flash-lite").to_s.strip.presence || "gemini-3.5-flash-lite"
    end

    def amba_street_factor
      ENV.fetch("AMBA_STREET_FACTOR", "1.32").to_f
    end

    def amba_avg_speed_kmh
      ENV.fetch("AMBA_AVG_SPEED_KMH", "25").to_f
    end
  end
end
