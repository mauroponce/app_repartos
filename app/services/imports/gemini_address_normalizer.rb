require "net/http"
require "json"
require "uri"

module Imports
  # Normaliza lotes de direcciones/padrones usando `gemini-3.5-flash-lite`
  # contra la lista cerrada de localidades (tabla `localities`, Georef AR) de las
  # jurisdicciones de la empresa (su provincia, o CABA + Buenos Aires si opera en AMBA).
  class GeminiAddressNormalizer
    BATCH_SIZE = 40
    TIMEOUT_SECONDS = 25

    def initialize(company:, api_key: Rutahoy::Config.gemini_api_key, model: Rutahoy::Config.gemini_model)
      @company = company
      @api_key = api_key
      @model = model
      @provinces = company.service_province_names
      @valid_localities = company.service_localities.to_a
      @localities_by_id = @valid_localities.index_by(&:id)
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

    def normalize_rows(import_rows)
      import_rows.each_slice(BATCH_SIZE) do |slice|
        if @api_key.present?
          ai_results = call_gemini_batch(slice)
          apply_results(slice, ai_results)
        else
          apply_deterministic_fallback(slice, note: "Normalización local (GEMINI_API_KEY no configurada)")
        end
      end
    end

    private

    def call_gemini_batch(slice)
      payload_rows = slice.map do |row|
        {
          row_number: row.row_number,
          raw_data: row.raw_data,
          pre_name: row.normalized_name,
          pre_street: row.normalized_street,
          pre_number: row.normalized_street_number,
          pre_locality: extract_raw_locality(row)
        }
      end

      prompt = <<~PROMPT
        Sos un normalizador de padrones de clientes para logística en #{@scope_label}, Argentina.
        Normalizá cada fila del siguiente JSON y devolvé EXCLUSIVAMENTE un array JSON con un objeto por fila.

        Catálogo CERRADO de localidades válidas (#{@scope_label}), una por línea con formato `id|Localidad[|Partido/Departamento][|Provincia]`:
        #{catalog_lines}

        Reglas estrictas:
        1. Separar `street` (sin abreviaturas confusas, ej. "Av. Hipólito Yrigoyen") y `street_number` (solo dígitos de altura si existe, o null).
        2. `locality_id` DEBE ser el `id` numérico de una línea del catálogo, o `null` si la fila no corresponde a ninguna localidad del catálogo o es ambigua (ej. el nombre existe en varios partidos y la fila no permite distinguirlo). No inventes ids.
        3. Corregir errores de tipeo obvios en nombres de localidad (ej. "Banfild" -> "Banfield", "Lomas" -> "Lomas de Zamora"). Usá el partido o la provincia de la fila, si vienen, para desambiguar.
        4. Extraer `address_details` (piso, depto, local, entre calles) si estaba mezclado en la dirección.
        5. Esquema JSON de cada elemento:
           {"row_number": integer, "name": string, "street": string, "street_number": string|null, "address_details": string|null, "locality_id": integer|null, "note": string|null}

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
          responseMimeType: "application/json"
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

        loc = @localities_by_id[item["locality_id"].to_i] # ids fuera del catálogo se descartan
        row.update!(
          normalized_name: item["name"].to_s.strip.presence || row.normalized_name,
          normalized_street: item["street"].to_s.strip.presence || row.normalized_street,
          normalized_street_number: item["street_number"].to_s.strip.presence || row.normalized_street_number,
          normalized_address_details: item["address_details"].to_s.strip.presence || row.normalized_address_details,
          locality: loc || row.locality,
          gemini_notes: item["note"].to_s.strip.presence || (loc ? "Normalizado por #{@model}" : "Localidad no reconocida en #{@scope_label}")
        )
      end
    end

    def apply_deterministic_fallback(slice, note:)
      slice.each { |row| apply_deterministic_row(row, note: note) }
    end

    def apply_deterministic_row(row, note:)
      raw_loc = extract_raw_locality(row)
      loc = row.locality || Locality.find_in_province(@provinces, raw_loc)
      row.update!(
        locality: loc,
        gemini_notes: loc ? note : "#{note} · Localidad sin coincidencia (o ambigua) en #{@scope_label}"
      )
    end

    def extract_raw_locality(row)
      row.raw_data["localidad"] ||
        row.raw_data["ciudad"] ||
        row.raw_data["barrio"] ||
        row.raw_data["partido"] ||
        row.raw_data["city"] ||
        row.raw_data["locality"]
    end
  end
end
