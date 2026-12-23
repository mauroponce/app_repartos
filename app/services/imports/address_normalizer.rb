module Imports
  class AddressNormalizer
    BATCH_SIZE = 30

    WEEKDAY_TOKENS = {
      /\blunes\b|\blun\b/ => 1,
      /\bmartes\b|\bmar\b/ => 2,
      /\bmiercoles\b|\bmie\b/ => 3,
      /\bjueves\b|\bjue\b/ => 4,
      /\bviernes\b|\bvie\b/ => 5,
      /\bsabado\b|\bsab\b/ => 6,
      /\bdomingo\b|\bdom\b/ => 7
    }.freeze

    def initialize(company:)
      @provinces = company.service_province_names
      @active_drivers = company.users.where(role: "driver", active: true).order(:name).to_a
      @scope_label = company.service_area_label
    end

    def normalize_rows(import_rows)
      processed = 0
      import_rows.each_slice(BATCH_SIZE) do |slice|
        slice.each { |row| apply_deterministic_row(row) }
        processed += slice.size
        yield(processed) if block_given?
      end
    end

    private

    def apply_deterministic_row(row)
      raw_loc = extract_raw_value(row, :locality)
      loc = row.locality || Locality.find_in_province(@provinces, raw_loc)
      extracted = extract_all_raw_fields(row)
      parsed = build_deterministic_parsed(row, extracted)

      street = row.normalized_street.presence || extracted[:street]
      street_num = row.normalized_street_number.presence || extracted[:street_number]
      if street.present? && street_num.blank?
        if (sn = street.match(/\A(.+?)\s+s\/n\s*\z/i))
          street = sn[1].strip
        elsif (m = street.match(/\A(.+?)\s+(\d{1,6})\s*\z/))
          street = m[1].strip
          street_num = m[2].strip
        end
      end

      row.update!(
        normalized_name: row.normalized_name.presence || extracted[:name],
        normalized_phone: row.normalized_phone.presence || extracted[:phone],
        normalized_street: street,
        normalized_street_number: street_num,
        normalized_address_details: row.normalized_address_details.presence || extracted[:address_details],
        locality: loc,
        gemini_notes: loc ? nil : "Localidad sin coincidencia (o ambigua) en #{@scope_label}",
        raw_data: row.raw_data.except("_parsed").merge("_parsed" => parsed)
      )
    end

    def build_deterministic_parsed(row, extracted = extract_all_raw_fields(row))
      weekdays = parse_weekdays(extracted[:weekdays])
      interval_weeks = parse_interval_weeks(extracted[:frequency])
      tw = parse_time_window(extracted[:time_window])
      packages = extracted[:packages_count].to_s.strip.match?(/\A\d+\z/) ? extracted[:packages_count].to_i : nil
      driver_id = match_driver_id(extracted[:usual_driver])

      {
        "weekdays" => weekdays,
        "interval_weeks" => interval_weeks,
        "time_window_mode" => tw[:mode],
        "preferred_time" => tw[:preferred_time],
        "window_start" => tw[:window_start],
        "window_end" => tw[:window_end],
        "default_packages_count" => packages,
        "notes" => extracted[:notes],
        "usual_driver_id" => driver_id
      }
    end

    def parse_weekdays(raw_text)
      return [] if raw_text.blank?

      norm = Locality.normalize_text(raw_text)
      days = []
      WEEKDAY_TOKENS.each do |regex, day_num|
        days << day_num if norm.match?(regex)
      end
      days.uniq.sort
    end

    def parse_interval_weeks(raw_text)
      norm = Locality.normalize_text(raw_text.to_s)
      norm.include?("quincenal") || norm.include?("2") ? 2 : 1
    end

    def parse_time_window(raw_text)
      default = { mode: "any", preferred_time: nil, window_start: nil, window_end: nil }
      return default if raw_text.blank?

      norm = Locality.normalize_text(raw_text)
      if (m = raw_text.to_s.match(/(\d{1,2}:\d{2})\s*(?:a|-|hasta|–)\s*(\d{1,2}:\d{2})/i))
        ws = valid_hhmm(m[1])
        we = valid_hhmm(m[2])
        if ws && we && we > ws
          return { mode: "window", preferred_time: nil, window_start: ws, window_end: we }
        end
      end

      if (m = raw_text.to_s.strip.match(/\A(\d{1,2}:\d{2})\z/))
        pt = valid_hhmm(m[1])
        return { mode: "preferred", preferred_time: pt, window_start: nil, window_end: nil } if pt
      end

      if norm.include?("manana")
        { mode: "morning", preferred_time: nil, window_start: nil, window_end: nil }
      elsif norm.include?("tarde")
        { mode: "afternoon", preferred_time: nil, window_start: nil, window_end: nil }
      else
        default
      end
    end

    def valid_hhmm(val)
      return nil if val.blank?
      str = val.to_s.strip
      return nil unless (m = str.match(/\A(\d{1,2}):([0-5]\d)\z/))

      hour = m[1].to_i
      return nil unless hour.between?(0, 23)

      format("%02d:%s", hour, m[2])
    end

    def match_driver_id(raw_driver)
      return nil if raw_driver.blank? || @active_drivers.empty?

      target = Locality.normalize_text(raw_driver)
      return nil if target.blank?

      exact = @active_drivers.find { |d| Locality.normalize_text(d.name) == target }
      return exact.id if exact

      prefix_matches = @active_drivers.select do |d|
        norm_name = Locality.normalize_text(d.name)
        norm_name.split(" ").first == target || norm_name.start_with?("#{target} ")
      end
      prefix_matches.one? ? prefix_matches.first.id : nil
    end

    def extract_all_raw_fields(row)
      result = {}
      raw = row.raw_data.is_a?(Hash) ? row.raw_data.except("_parsed") : {}
      normalized_map = raw.each_with_object({}) do |(k, v), acc|
        nk = Locality.normalize_text(k.to_s).gsub(/[^a-z0-9]+/, "_").gsub(/\A_|_\z/, "")
        acc[nk] = v.to_s.strip.presence if nk.present?
      end

      Imports::ParseSpreadsheet::HEADER_ALIASES.each do |field, aliases|
        matched_key = aliases.find { |a| normalized_map.key?(a) }
        result[field] = normalized_map[matched_key] if matched_key
      end
      result
    end

    def extract_raw_value(row, field)
      extract_all_raw_fields(row)[field]
    end
  end
end
