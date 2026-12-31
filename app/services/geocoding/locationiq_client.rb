require "net/http"
require "json"
require "uri"

module Geocoding
  class LocationiqClient
    ENDPOINT = "https://us1.locationiq.com/v1/search"
    TIMEOUT_SECONDS = 8
    PROVIDER_LOCK = 7_301_920_641

    class RateLimitError < StandardError; end
    class TemporaryError < StandardError; end

    Candidate = Struct.new(:display_name, :latitude, :longitude, :location_status, :match_detail, :precise, :precision, keyword_init: true)

    def initialize(api_key: Rutahoy::Config.locationiq_api_key, min_interval: default_min_interval, raise_errors: false)
      @api_key = api_key
      @min_interval = min_interval.to_f
      @raise_errors = raise_errors
    end

    def configured?
      @api_key.present?
    end

    # Consulta puntual (sin autocompletado) con clasificación simple: confirmed / needs_review / unlocated
    # county: partido/departamento, para desambiguar localidades homónimas (ej. "Gerli")
    def search(street:, street_number: nil, locality:, province:, county: nil, limit: 5)
      return [] unless configured?
      return [] if street.blank? || locality.blank?

      query_street = [ street.to_s.strip, street_number.to_s.strip ].compact_blank.join(" ")
      params = {
        key: @api_key,
        street: query_street,
        city: locality.to_s.strip,
        county: county.to_s.strip.presence,
        state: province.to_s.strip,
        country: "Argentina",
        countrycodes: "ar",
        format: "json",
        addressdetails: 1,
        matchquality: 1,
        limit: limit
      }.compact

      results = request_json(params)
      if results.empty?
        # Reintento con query libre si la búsqueda estructurada no devolvió nada
        results = request_json(
          key: @api_key,
          q: [ query_street, locality, county, province, "Argentina" ].compact_blank.join(", "),
          countrycodes: "ar",
          format: "json",
          addressdetails: 1,
          matchquality: 1,
          limit: limit
        )
      end

      results.filter_map { |item| build_candidate(item, expected_street: street, expected_number: street_number, expected_locality: locality, expected_province: province) }
    end

    # Forward Geocoding para importación masiva:
    # "#{street} #{street_number}, #{locality.name}, #{province_name}, Argentina"
    def forward_geocode(street:, street_number: nil, locality:, province_name: nil, limit: 1)
      return [] unless configured?
      return [] if street.blank? || locality.blank?

      loc_name = locality.respond_to?(:name) ? locality.name : locality.to_s
      prov_name = province_name.presence || (locality.respond_to?(:province_name) ? locality.province_name : nil)
      county_name = locality.respond_to?(:name_ambiguous?) && locality.name_ambiguous? ? locality.department_name : nil

      query_street = [ street.to_s.strip, street_number.to_s.strip ].compact_blank.join(" ")
      query = [ query_street, loc_name, county_name, prov_name, "Argentina" ].compact_blank.join(", ")

      results = request_json(
        key: @api_key,
        q: query,
        countrycodes: "ar",
        format: "json",
        addressdetails: 1,
        matchquality: 1,
        limit: limit
      )

      results.filter_map { |item| build_candidate(item, expected_street: street, expected_number: street_number, expected_locality: loc_name, expected_province: prov_name) }
    end

    # Arma la consulta desde una Locality del catálogo: provincia de la localidad
    # y partido/departamento solo si el nombre es ambiguo dentro de la provincia.
    def search_address(street:, street_number:, locality:, limit: 5)
      return [] if locality.blank?

      search(
        street: street,
        street_number: street_number,
        locality: locality.name,
        province: locality.province_name,
        county: (locality.department_name if locality.name_ambiguous?),
        limit: limit
      )
    end

    private

    def default_min_interval
      rps = Rutahoy::Config.locationiq_rps.to_f
      rps.positive? ? (1.0 / rps) : 0.0
    end

    def request_json(params)
      uri = URI(ENDPOINT)
      uri.query = URI.encode_www_form(params)

      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = true
      http.open_timeout = TIMEOUT_SECONDS
      http.read_timeout = TIMEOUT_SECONDS

      response = with_provider_lock { http.request(Net::HTTP::Get.new(uri)) }
      return [] if response.code.to_i == 404
      raise RateLimitError, "LocationIQ rate limit (429)" if response.code.to_i == 429
      raise TemporaryError, "LocationIQ no respondió correctamente" if @raise_errors && !response.is_a?(Net::HTTPSuccess)
      return [] unless response.is_a?(Net::HTTPSuccess)

      parsed = JSON.parse(response.body)
      parsed.is_a?(Array) ? parsed : []
    rescue JSON::ParserError, Net::OpenTimeout, Net::ReadTimeout, SocketError => e
      Rails.logger.warn("[LocationIQ] Error consultando #{uri.host}: #{e.message}")
      raise TemporaryError, "No se pudo consultar LocationIQ" if @raise_errors
      []
    end

    def with_provider_lock
      ActiveRecord::Base.connection_pool.with_connection do |connection|
        connection.execute("SELECT pg_advisory_lock(#{PROVIDER_LOCK})")
        begin
          sleep(@min_interval) if @min_interval.positive?
          yield
        ensure
          connection.execute("SELECT pg_advisory_unlock(#{PROVIDER_LOCK})")
        end
      end
    end

    def build_candidate(item, expected_street:, expected_number:, expected_locality:, expected_province: nil)
      lat = Float(item["lat"], exception: false)
      lon = Float(item["lon"], exception: false)
      return nil unless lat&.finite? && lon&.finite? && lat.between?(-90, 90) && lon.between?(-180, 180)

      addr = item["address"] || {}
      found_province = addr["state"].presence || addr["province"].presence
      if found_province.present? && expected_province.present? &&
          normalize_province(found_province) != normalize_province(expected_province)
        return nil
      end
      found_house = addr["house_number"].to_s.strip
      found_road = addr["road"].to_s.strip
      found_city_parts = [ addr["suburb"], addr["town"], addr["city"], addr["village"], addr["neighbourhood"], addr["municipality"] ].compact_blank
      norm_expected_loc = Locality.normalize_text(expected_locality)
      exact_locality = found_city_parts.any? { |p| Locality.normalize_text(p) == norm_expected_loc }

      expected_digits = expected_number.to_s.gsub(/\D/, "")
      found_digits = found_house.gsub(/\D/, "")
      exact_number = expected_digits.present? && found_digits.present? && found_digits == expected_digits
      expected_road = Locality.normalize_text(expected_street).gsub(/\bavenida\b/, "av").gsub(/\bcalle\b/, "").squish
      actual_road = Locality.normalize_text(found_road).gsub(/\bavenida\b/, "av").gsub(/\bcalle\b/, "").squish
      exact_street = expected_road.present? && expected_road == actual_road
      return nil if found_road.present? && !exact_street
      return nil if found_city_parts.any? && !exact_locality
      return nil if expected_digits.present? && found_digits.present? && found_digits != expected_digits

      match_code = item.dig("matchquality", "matchcode").to_s
      precise = exact_number && exact_street && exact_locality && match_code == "exact" &&
        expected_number.to_s.strip.match?(/\A\d+\z/) && found_house.match?(/\A\d+\z/)

      status = if precise
        "confirmed"
      else
        "needs_review"
      end

      detail = if status == "confirmed"
        "Coincidencia exacta de calle y altura"
      elsif found_road.present?
        "Coincidencia aproximada (revisar altura/pin)"
      else
        "Coincidencia general de zona"
      end

      Candidate.new(
        display_name: item["display_name"].to_s,
        latitude: lat.round(7),
        longitude: lon.round(7),
        location_status: status,
        match_detail: detail,
        precision: precise ? "house_number" : found_road.present? ? "street" : "area",
        precise: precise
      )
    end

    def normalize_province(name)
      normalized = Locality.normalize_text(name).sub(/\Aprovincia de /, "")
      [ "capital federal", "ciudad autonoma de buenos aires", "caba" ].include?(normalized) ? "ciudad autonoma de buenos aires" : normalized
    end
  end
end
