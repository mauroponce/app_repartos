require "net/http"
require "json"
require "uri"

module Imports
  # Normaliza lotes de padrones usando `gemini-3.5-flash-lite` con `responseSchema` JSON
  # contra el catálogo cerrado de localidades válidas de la empresa y sus repartidores activos.
  class GeminiAddressNormalizer
    BATCH_SIZE = 30
    TIMEOUT_SECONDS = 30

    WEEKDAY_TOKENS = {
      /\blunes\b|\blun\b/ => 1,
      /\bmartes\b|\bmar\b/ => 2,
      /\bmiercoles\b|\bmie\b/ => 3,
      /\bjueves\b|\bjue\b/ => 4,
      /\bviernes\b|\bvie\b/ => 5,
      /\bsabado\b|\bsab\b/ => 6,
      /\bdomingo\b|\bdom\b/ => 7
    }.freeze

    RESPONSE_SCHEMA = {
      type: "ARRAY",
      items: {
        type: "OBJECT",
        properties: {
          row_number: { type: "INTEGER" },
          normalized_code: { type: "STRING", nullable: true },
          normalized_name: { type: "STRING", nullable: true },
          normalized_phone: { type: "STRING", nullable: true },
          normalized_street: { type: "STRING", nullable: true },
          normalized_street_number: { type: "STRING", nullable: true },
          normalized_address_details: { type: "STRING", nullable: true },
          locality_id: { type: "INTEGER", nullable: true },
          gemini_notes: { type: "STRING", nullable: true },
          parsed: {
            type: "OBJECT",
            properties: {
              weekdays: { type: "ARRAY", items: { type: "INTEGER" } },
              interval_weeks: { type: "INTEGER", nullable: true },
              time_window_mode: {
                type: "STRING",
                enum: TimeWindowable::TIME_WINDOW_MODES,
                nullable: true
              },
              preferred_time: { type: "STRING", nullable: true },
              window_start: { type: "STRING", nullable: true },
              window_end: { type: "STRING", nullable: true },
              default_packages_count: { type: "INTEGER", nullable: true },
              notes: { type: "STRING", nullable: true },
              usual_driver_id: { type: "INTEGER", nullable: true }
            }
          }
        },
        required: %w[
          row_number
          normalized_name
          normalized_street
          locality_id
          parsed
        ]
      }
    }.freeze

    def initialize(company:, api_key: Rutahoy::Config.gemini_api_key, model: Rutahoy::Config.gemini_model)
      @company = company
      @api_key = api_key
      @model = model
      @provinces = company.service_province_names
      @valid_localities = company.service_localities.to_a
      @localities_by_id = @valid_localities.index_by(&:id)
      @active_drivers = company.users.where(role: "driver", active: true).order(:name).to_a
      @drivers_by_id = @active_drivers.index_by(&:id)
      @scope_label = company.service_area_label
    end

    # Catálogo compacto "id|Localidad" (+ partido/provincia solo si hace falta desambiguar)
    def catalog_lines
      @catalog_lines ||= begin
        homonyms = @valid_localities.group_by(&:normalized_name)
        @valid_localities.map do |loc|
          extra = []
          same_name = homonyms[loc.normalized_name]
          if same_name.size > 1
            extra << loc.department_name if loc.department_name.present?
            extra << loc.province_name if same_name.map(&:province_name).uniq.size > 1
          end
          [ loc.id, loc.name, *extra ].join("|")
        end.join("\n")
      end
    end

    def drivers_catalog_lines
      @drivers_catalog_lines ||= if @active_drivers.empty?
        "(sin repartidores activos)"
      else
        @active_drivers.map { |d| "#{d.id}|#{d.name}" }.join("\n")
      end
    end

    def normalize_rows(import_rows)
      processed = 0
      import_rows.each_slice(BATCH_SIZE) do |slice|
        if @api_key.present?
          ai_results = call_gemini_batch(slice)
          apply_results(slice, ai_results)
        else
          apply_deterministic_fallback(slice, note: "Normalización local (GEMINI_API_KEY no configurada)")
        end
        processed += slice.size
        yield(processed) if block_given?
      end
    end

    private

    def call_gemini_batch(slice)
      payload_rows = slice.map do |row|
        {
          row_number: row.row_number,
          raw_data: row.raw_data.except("_parsed"),
          pre_code: row.normalized_code,
          pre_name: row.normalized_name,
          pre_phone: row.normalized_phone,
          pre_street: row.normalized_street,
          pre_number: row.normalized_street_number,
          pre_details: row.normalized_address_details,
          pre_locality: extract_raw_value(row, :locality)
        }
      end

      prompt = <<~PROMPT
        Sos un normalizador de padrones de clientes para logística de reparto en #{@scope_label}, Argentina.
        Normalizá cada fila del JSON de entrada y devolvé EXCLUSIVAMENTE un array JSON respetando el schema.

        1) Catálogo CERRADO de localidades válidas (#{@scope_label}), formato `id|Localidad[|Partido][|Provincia]`:
        #{catalog_lines}

        2) Repartidores activos de la empresa, formato `id|Nombre`:
        #{drivers_catalog_lines}

        Reglas estrictas:
        - `normalized_street`: nombre de calle limpio y capitalizado (ej. "Av. Hipólito Yrigoyen"), sin altura ni piso. Si es intersección (ej. "Camino Negro y Recondo"), dejarla en `normalized_street` y `normalized_street_number: null`. Si dice "s/n", quitar "s/n" y dejar `normalized_street_number: null`.
        - `normalized_street_number`: solo dígitos de la altura si existe, o `null`.
        - `normalized_address_details`: piso, depto, local, entre calles o referencia si vino en columna dedicada o mezclado en dirección.
        - `locality_id`: EXCLUSIVAMENTE un `id` entero válido del catálogo de localidades pasado arriba, o `null` si no pertenece al catálogo o es ambiguo sin partido que lo desambigüe. NUNCA inventar IDs.
        - `parsed`:
          - `weekdays`: array de enteros ISO 1..7 (1=Lunes, 2=Martes, 3=Miércoles, 4=Jueves, 5=Viernes, 6=Sábado, 7=Domingo) según los días de entrega, o `[]` si es puntual/vacío.
          - `interval_weeks`: `1` (Semanal) o `2` (Quincenal). Default `1` si tiene días de entrega.
          - `time_window_mode`: `"any"`, `"morning"`, `"afternoon"`, `"preferred"` (si hay una hora puntual HH:MM) o `"window"` (si hay rango desde-hasta HH:MM).
          - `preferred_time`, `window_start`, `window_end`: formato `"HH:MM"` (24h) cuando corresponda, o `null`.
          - `default_packages_count`: entero >= 0 si indica bultos habituales, o `null`.
          - `notes`: observaciones de entrega limpias, o `null`.
          - `usual_driver_id`: ID entero de los repartidores activos si hay coincidencia clara por nombre/pila con `Repartidor Habitual`, o `null`.

        Filas de entrada:
        #{payload_rows.to_json}
      PROMPT

      uri = URI("https://generativelanguage.googleapis.com/v1beta/models/#{@model}:generateContent?key=#{@api_key}")
      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = true
      http.open_timeout = 10
      http.read_timeout = TIMEOUT_SECONDS

      req = Net::HTTP::Post.new(uri)
      req["Content-Type"] = "application/json"
      req.body = {
        contents: [ { parts: [ { text: prompt } ] } ],
        generationConfig: {
          temperature: 0.1,
          responseMimeType: "application/json",
          responseSchema: RESPONSE_SCHEMA
        }
      }.to_json

      res = http.request(req)
      unless res.is_a?(Net::HTTPSuccess)
        Rails.logger.warn("[GeminiAddressNormalizer] Respuesta HTTP #{res.code} de #{@model}: #{res.body.to_s.truncate(300)}")
        return nil
      end

      body = JSON.parse(res.body)
      text = body.dig("candidates", 0, "content", "parts", 0, "text")
      return nil if text.blank?

      parsed = JSON.parse(text)
      parsed.is_a?(Array) ? parsed.index_by { |item| item["row_number"].to_i } : nil
    rescue StandardError => e
      Rails.logger.warn("[GeminiAddressNormalizer] Error llamando a #{@model}: #{e.message}")
      nil
    end

    def apply_results(slice, ai_results)
      if ai_results.nil?
        apply_deterministic_fallback(slice, note: "Normalización local (fallback)")
        return
      end

      slice.each do |row|
        item = ai_results[row.row_number]
        if item.nil?
          apply_deterministic_row(row, note: "Sin respuesta IA para la fila")
          next
        end

        raw_loc_id = item["locality_id"]
        loc = raw_loc_id.present? ? @localities_by_id[raw_loc_id.to_i] : nil
        fallback_parsed = build_deterministic_parsed(row)
        merged_parsed = sanitize_parsed(item["parsed"], fallback_parsed)

        name_val = (item["normalized_name"] || item["name"]).to_s.strip.presence || row.normalized_name
        code_val = item.key?("normalized_code") ? (item["normalized_code"].to_s.strip.presence || row.normalized_code) : row.normalized_code
        phone_val = item.key?("normalized_phone") ? (item["normalized_phone"].to_s.strip.presence || row.normalized_phone) : row.normalized_phone
        street_val = (item["normalized_street"] || item["street"]).to_s.strip.presence || row.normalized_street
        number_val = if item.key?("normalized_street_number") || item.key?("street_number")
          (item["normalized_street_number"] || item["street_number"]).to_s.strip.presence
        else
          row.normalized_street_number
        end
        details_val = (item["normalized_address_details"] || item["address_details"]).to_s.strip.presence || row.normalized_address_details
        note_val = (item["gemini_notes"] || item["note"]).to_s.strip.presence ||
                   (loc ? "Normalizado por #{@model}" : "Localidad no reconocida en #{@scope_label}")

        row.update!(
          normalized_code: code_val,
          normalized_name: name_val,
          normalized_phone: phone_val,
          normalized_street: street_val,
          normalized_street_number: number_val,
          normalized_address_details: details_val,
          locality: loc,
          gemini_notes: note_val,
          raw_data: row.raw_data.except("_parsed").merge("_parsed" => merged_parsed)
        )
      end
    end

    def apply_deterministic_fallback(slice, note:)
      slice.each { |row| apply_deterministic_row(row, note: note) }
    end

    def apply_deterministic_row(row, note:)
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
        normalized_code: row.normalized_code.presence || extracted[:code],
        normalized_name: row.normalized_name.presence || extracted[:name],
        normalized_phone: row.normalized_phone.presence || extracted[:phone],
        normalized_street: street,
        normalized_street_number: street_num,
        normalized_address_details: row.normalized_address_details.presence || extracted[:address_details],
        locality: loc,
        gemini_notes: loc ? note : "#{note} · Localidad sin coincidencia (o ambigua) en #{@scope_label}",
        raw_data: row.raw_data.except("_parsed").merge("_parsed" => parsed)
      )
    end

    def sanitize_parsed(ai_hash, fallback)
      return fallback unless ai_hash.is_a?(Hash)

      weekdays = if ai_hash["weekdays"].is_a?(Array)
        ai_hash["weekdays"].map(&:to_i).select { |d| d.between?(1, 7) }.uniq.sort
      else
        fallback["weekdays"]
      end

      interval_raw = ai_hash["interval_weeks"]
      interval = [ 1, 2 ].include?(interval_raw.to_i) ? interval_raw.to_i : fallback["interval_weeks"]

      mode_raw = ai_hash["time_window_mode"].to_s.strip
      mode = TimeWindowable::TIME_WINDOW_MODES.include?(mode_raw) ? mode_raw : fallback["time_window_mode"]
      pref_time = valid_hhmm(ai_hash["preferred_time"]) || (mode == "preferred" ? fallback["preferred_time"] : nil)
      win_start = valid_hhmm(ai_hash["window_start"]) || (mode == "window" ? fallback["window_start"] : nil)
      win_end = valid_hhmm(ai_hash["window_end"]) || (mode == "window" ? fallback["window_end"] : nil)

      if mode == "preferred" && pref_time.blank?
        mode = "any"
      elsif mode == "window" && (win_start.blank? || win_end.blank? || win_end <= win_start)
        mode = "any"
        win_start = nil
        win_end = nil
      end

      pref_time = nil unless mode == "preferred"
      unless mode == "window"
        win_start = nil
        win_end = nil
      end

      pkg_raw = ai_hash["default_packages_count"]
      packages = if !pkg_raw.nil? && pkg_raw.to_s.strip.match?(/\A\d+\z/)
        pkg_raw.to_i
      else
        fallback["default_packages_count"]
      end

      notes = ai_hash.key?("notes") ? (ai_hash["notes"].to_s.strip.presence || fallback["notes"]) : fallback["notes"]

      driver_id_raw = ai_hash["usual_driver_id"]
      driver_id = if driver_id_raw.present? && @drivers_by_id.key?(driver_id_raw.to_i)
        driver_id_raw.to_i
      else
        fallback["usual_driver_id"]
      end

      {
        "weekdays" => weekdays,
        "interval_weeks" => interval,
        "time_window_mode" => mode,
        "preferred_time" => pref_time,
        "window_start" => win_start,
        "window_end" => win_end,
        "default_packages_count" => packages,
        "notes" => notes,
        "usual_driver_id" => driver_id
      }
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
