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
      parsed, errors = build_deterministic_parsed(extracted)

      street = row.normalized_street.presence || extracted[:street]
      street_num = row.normalized_street_number.presence || extracted[:street_number]
      street_num = nil if street_num.to_s.match?(/\As\/n\z/i)
      if street.present? && street_num.blank? && !extracted.key?(:street_number)
        if (sn = street.match(/\A(.+?)\s+s\/n\s*\z/i))
          street = sn[1].strip
        elsif (m = street.match(/\A(.+?)\s+(\d{1,6})\s*\z/))
          street = m[1].strip
          street_num = m[2].strip
        end
      end

      warnings = []
      if parsed["interval_weeks"] == 2 && parsed["next_visit"].blank?
        warnings << "Revisá el ciclo quincenal: las nuevas recurrencias necesitan fecha de próxima visita."
      end

      row.update!(
        normalized_name: row.normalized_name.presence || extracted[:name],
        normalized_phone: row.normalized_phone.presence || extracted[:phone],
        normalized_street: street,
        normalized_street_number: street_num,
        normalized_address_details: row.normalized_address_details.presence || extracted[:address_details],
        locality: loc,
        raw_data: row.raw_data.except("_parsed", "_validation_errors").merge("_parsed" => parsed, "_validation_errors" => errors, "_review_warnings" => warnings, "_normalizer_version" => 1)
      )
    end

    def build_deterministic_parsed(extracted)
      parsed = {}
      errors = []
      if extracted[:weekdays].present?
        days = parse_weekdays(extracted[:weekdays])
        days ? parsed["weekdays"] = days : errors << "Días de entrega inválidos: #{extracted[:weekdays]}."
      end
      if extracted[:frequency].present?
        interval = { "semanal" => 1, "1" => 1, "quincenal" => 2, "2" => 2 }[Locality.normalize_text(extracted[:frequency])]
        interval ? parsed["interval_weeks"] = interval : errors << "Frecuencia inválida: #{extracted[:frequency]}."
      end
      if extracted[:time_window].present?
        window = parse_time_window(extracted[:time_window])
        if window
          parsed.merge!(window.stringify_keys)
        else
          errors << "Franja horaria inválida: #{extracted[:time_window]}."
        end
      end
      if extracted[:next_visit].present?
        date = parse_next_visit(extracted[:next_visit])
        date ? parsed["next_visit"] = date.iso8601 : errors << "Fecha de próxima visita inválida: #{extracted[:next_visit]}."
      end
      if parsed["next_visit"].present? && parsed["weekdays"].present? && !parsed["weekdays"].include?(Date.iso8601(parsed["next_visit"]).cwday)
        errors << "La fecha de próxima visita no coincide con los días de entrega."
      end
      if extracted[:packages_count].present?
        count = extracted[:packages_count].to_s.strip
        count.match?(/\A\d+\z/) ? parsed["default_packages_count"] = count.to_i : errors << "Cantidad habitual inválida: #{count}."
      end
      if extracted[:usual_driver].present?
        driver_id = match_driver_id(extracted[:usual_driver])
        driver_id ? parsed["usual_driver_id"] = driver_id : errors << "Repartidor inexistente, inactivo o ambiguo: #{extracted[:usual_driver]}."
      end
      parsed["notes"] = extracted[:notes] if extracted[:notes].present?
      [ parsed, errors ]
    end

    def parse_weekdays(raw_text)
      norm = Locality.normalize_text(raw_text)
      days = WEEKDAY_TOKENS.filter_map { |regex, day| day if norm.match?(regex) }
      remainder = WEEKDAY_TOKENS.keys.reduce(norm) { |text, regex| text.gsub(regex, " ") }
      remainder = remainder.gsub(/\b(y|e)\b|[,;\/\s]+/, "")
      days.any? && remainder.blank? ? days.uniq.sort : nil
    end

    def parse_time_window(raw_text)
      text = raw_text.to_s.strip
      norm = Locality.normalize_text(text)
      mode = { "manana" => "morning", "tarde" => "afternoon", "sin horario" => "any", "cualquier horario" => "any" }[norm]
      return { time_window_mode: mode } if mode

      if (match = text.match(/\A(\d{1,2}:\d{2})\s*(?:a|-|hasta|–)\s*(\d{1,2}:\d{2})\z/i))
        first = valid_hhmm(match[1])
        last = valid_hhmm(match[2])
        return { time_window_mode: "window", window_start: first, window_end: last } if first && last && last > first
      elsif (time = valid_hhmm(text))
        return { time_window_mode: "preferred", preferred_time: time }
      end
      nil
    end

    def parse_next_visit(value)
      text = value.to_s.strip
      format = if text.match?(/\A\d{4}-\d{2}-\d{2}\z/)
        "%Y-%m-%d"
      elsif text.match?(/\A\d{2}\/\d{2}\/\d{4}\z/)
        "%d/%m/%Y"
      end
      Date.strptime(text, format) if format
    rescue Date::Error
      nil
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

      exact = @active_drivers.select { |d| Locality.normalize_text(d.name) == target }
      return exact.first.id if exact.one?
      return nil if exact.many?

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

    public :parse_time_window
  end
end
