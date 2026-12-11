require "digest"

module OperationImports
  class Normalizer
    WEEKDAYS = { "lunes" => 1, "martes" => 2, "miercoles" => 3, "jueves" => 4, "viernes" => 5, "sabado" => 6, "domingo" => 7 }.freeze
    TYPES = %w[visita_semanal pedido_semanal pedido_puntual].freeze

    def self.key(value)
      Geocoding::Address.fold(value)
    end

    def self.call(raw)
      data = raw.transform_values { |value| value.to_s.strip }
      excel_date_1904 = raw.key?("__excel_date_1904") ? raw["__excel_date_1904"] : nil
      data.delete("__excel_date_1904")
      issues = []
      %w[cliente localidad calle].each { |field| issues << "Falta #{field}" if data[field].blank? }
      %w[repartidor cliente localidad calle nombre_producto codigo_cliente referencia_pedido].each do |field|
        issues << "#{field} supera el límite" if data[field].to_s.length > (field == "cliente" ? 90 : 255)
      end
      issues << "Tipo de pedido inválido" unless TYPES.include?(data["tipo_pedido"])
      if data["tipo_pedido"] == "pedido_puntual"
        date = parse_date(data["fecha_puntual"], excel_date_1904: excel_date_1904)
        issues << "Fecha puntual inválida" unless date
        issues << "Un pedido puntual no lleva día semanal" if data["dia_semana"].present?
        data["fecha_puntual"] = date&.iso8601
      else
        day = WEEKDAYS[key(data["dia_semana"])] || (data["dia_semana"].to_i if data["dia_semana"].to_s.match?(/\A[1-7]\z/))
        issues << "Día semanal inválido" unless day
        issues << "Una programación no lleva fecha puntual" if data["fecha_puntual"].present?
        data["dia_semana"] = day
      end
      if data["hora_desde"].present? || data["hora_hasta"].present?
        from = parse_time(data["hora_desde"])
        to = parse_time(data["hora_hasta"])
        issues << "Horario incompleto o inválido" unless from && to && from < to
        data["hora_desde"], data["hora_hasta"] = from, to
      else
        data["hora_desde"], data["hora_hasta"] = nil, nil
      end
      if data["hora_preferida"].present?
        data["hora_preferida"] = parse_time(data["hora_preferida"])
        issues << "Horario preferido inválido" unless data["hora_preferida"]
        issues << "Elegí preferencia o ventana" if data["hora_desde"].present? || data["hora_hasta"].present?
      end
      if data["tipo_pedido"] == "visita_semanal"
        issues << "Una visita no lleva mercadería" if data["nombre_producto"].present? || data["cantidad_producto"].present?
      elsif data["tipo_pedido"].in?(TYPES)
        issues << "Falta producto" if data["nombre_producto"].blank?
        quantity = parse_quantity(data["cantidad_producto"])
        issues << "Cantidad inválida" unless quantity
        data["cantidad_producto"] = quantity&.to_s
      end
      if data["orden_visita"].present?
        order = Integer(data["orden_visita"], exception: false)
        issues << "Orden de visita inválido" unless order && order.between?(1, 1_000_000)
        data["orden_visita"] = order
      else
        data["orden_visita"] = nil
      end
      data["customer_key"] = if data["codigo_cliente"].present?
        "code:#{key(data['codigo_cliente'])}"
      else
        "address:#{[ 'cliente', 'calle', 'localidad' ].map { |field| key(data[field]) }.join('|')}"
      end
      data["driver_key"] = key(data["repartidor"])
      data["address_identity_key"] = %w[cliente calle localidad].map { |field| key(data[field]) }.join("|")
      data["geocode_address_key"] = %w[calle localidad].map { |field| key(data[field]) }.join("|")
      data["product_key"] = key(data["nombre_producto"])
      # Driver and time belong to the content being reconciled. Including them
      # here would silently create a second record when an assignment changes.
      identity = [ data["customer_key"], data["tipo_pedido"], data["fecha_puntual"], data["dia_semana"] ]
      identity << "ref:#{key(data['referencia_pedido'])}" if data["referencia_pedido"].present?
      data["group_key"] = Digest::SHA256.hexdigest(identity.join("\0"))
      data["identity_version"] = 2
      [ data, issues ]
    end

    def self.parse_date(value, excel_date_1904: nil)
      return nil if value.blank?
      text = value.to_s.strip
      if text.match?(/\A\d{1,6}(?:\.0+)?\z/) && !excel_date_1904.nil?
        serial = text.to_i
        return nil unless serial.between?(excel_date_1904 ? 0 : 1, 2_958_465)
        return Date.new(1904, 1, 1) + serial if excel_date_1904
        return nil if serial == 60 # Excel's fictitious 1900-02-29.
        return Date.new(1899, 12, 31) + serial - (serial > 60 ? 1 : 0)
      end
      return Date.iso8601(text) if text.match?(/\A\d{4}-\d{2}-\d{2}\z/)
      if (match = text.match(/\A(\d{1,2})\/(\d{1,2})\/(\d{4})\z/))
        return Date.new(match[3].to_i, match[2].to_i, match[1].to_i)
      end
      nil
    rescue Date::Error
      nil
    end

    def self.parse_time(value)
      return nil if value.blank?
      text = value.to_s.strip
      if text.match?(/\A(?:0?\.\d+|0)\z/)
        minutes = (BigDecimal(text) * 1440).round.to_i
        return format("%02d:%02d", minutes / 60, minutes % 60) if minutes.between?(0, 1439)
      end
      return format("%02d:00", text.to_i) if text.match?(/\A\d{1,2}\z/) && text.to_i < 24
      match = text.match(/\A(\d{1,2}):(\d{2})(?::00)?\z/)
      format("%02d:%02d", match[1].to_i, match[2].to_i) if match && match[1].to_i < 24 && match[2].to_i < 60
    end

    def self.parse_quantity(value)
      quantity = BigDecimal(value.to_s.tr(",", "."))
      quantity if quantity > 0 && quantity < 1_000_000_000
    rescue ArgumentError
      nil
    end
  end
end
