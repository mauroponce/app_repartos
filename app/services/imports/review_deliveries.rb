module Imports
  class ReviewDeliveries
    def initialize(batch:)
      @batch = batch
      @company = batch.company
    end

    def call
      rows = @batch.rows.order(:row_number).to_a
      customers = @company.customers.active.where(external_code: rows.map { |r| r.data["customer_code"].to_s.strip }.reject(&:blank?)).index_by(&:external_code)
      names = @company.customers.active.where(name: rows.map { |r| r.data["customer_name"].to_s.strip }.reject(&:blank?)).group_by(&:name)
      codes = rows.map { |r| r.data["external_code"].to_s.strip }.reject(&:blank?)
      dates = rows.filter_map { |r| parse_date(r.data["scheduled_date"]) }.uniq
      existing = @company.deliveries.where(external_code: codes).or(@company.deliveries.where(scheduled_date: dates)).includes(stop: :delivery_route).to_a
      by_code = existing.filter_map { |d| [ d.external_code, d ] if d.external_code.present? }.to_h
      by_remito = existing.select { |d| d.remito_number.present? }.group_by { |d| [ d.customer_id, d.scheduled_date, d.remito_number ] }
      manual_by_remito = @company.stops.where(scheduled_date: dates).where.not(remito_number: nil)
        .left_joins(:deliveries).where(deliveries: { id: nil })
        .pluck("stops.customer_id", "stops.scheduled_date", "stops.remito_number").to_set
      seen = {}
      seen_remitos = {}

      rows.each do |row|
        if row.excluded?
          row.update!(status: "excluded", message: "Excluida por administración")
          next
        end
        data = row.data.transform_values { |value| value.to_s.strip }
        customer = row.customer_id.present? ? @company.customers.active.find_by(id: row.customer_id) : nil
        customer ||= customers[data["customer_code"]] if data["customer_code"].present?
        ambiguous_name = false
        if customer.nil? && data["customer_code"].blank? && data["customer_name"].present?
          matches = names[data["customer_name"]] || []
          customer = matches.first if matches.one?
          ambiguous_name = matches.many?
        end
        error = ambiguous_name ? "Hay varios clientes con ese nombre; elegí el correcto." : validate_data(data, customer)
        if data["customer_code"].present? && customer && customer.external_code != data["customer_code"]
          error = "El código de cliente no coincide con el cliente elegido."
        end
        if error
          row.update!(status: "invalid", message: error, customer: customer)
          next
        end

        date = parse_date(data["scheduled_date"])
        code = data["external_code"].presence
        remito = data["remito_number"].presence
        identity = code ? [ "code", code ] : [ "remito", customer.id, date, remito ]
        if seen.key?(identity)
          prior = seen[identity]
          same = prior[:customer_id] == customer.id && prior[:date] == date && prior[:attributes] == delivery_attributes(data)
          row.update!(status: same ? "duplicate" : "conflict",
            message: same ? "Repetida en la fila #{prior[:row_number]} de esta planilla." : "El mismo código tiene datos distintos en la fila #{prior[:row_number]}.", customer: customer)
          next
        end
        seen[identity] = { row_number: row.row_number, customer_id: customer.id, date: date,
          attributes: delivery_attributes(data) }
        remito_key = [ customer.id, date, remito ] if remito
        if remito_key && seen_remitos.key?(remito_key)
          row.update!(status: "conflict", message: "El remito ya aparece en la fila #{seen_remitos[remito_key]}; corregí o excluí.", customer: customer)
          next
        end
        seen_remitos[remito_key] = row.row_number if remito_key

        matching_remitos = by_remito[[ customer.id, date, remito ]] || []
        found = code ? (by_code[code] || matching_remitos.find { |delivery| delivery.external_code.nil? }) : matching_remitos.first
        if !found && remito && manual_by_remito.include?([ customer.id, date, remito ])
          row.update!(status: "conflict", message: "Ya existe una parada manual con este remito; conciliá antes de importar.", customer: customer)
          next
        end
        if code && remito && matching_remitos.any? { |d| d != found && d.external_code != code }
          row.update!(status: "conflict", message: "Ese remito ya pertenece a otra entrega del cliente en esta fecha.", customer: customer)
          next
        end
        if !code && matching_remitos.size > 1
          row.update!(status: "conflict", message: "Remito ambiguo: indicá un código externo de entrega.", customer: customer)
          next
        end
        if !code && found&.external_code.present?
          row.update!(status: "conflict", message: "Esta entrega ya tiene código externo; indicá ese código para conciliarla.", customer: customer)
          next
        end
        if found && (found.customer_id != customer.id || found.scheduled_date != date)
          row.update!(status: "conflict", message: "El código ya pertenece a otro cliente o fecha. Resolvelo antes de importar.", customer: customer)
          next
        end
        if found && found.stop.closed?
          row.update!(status: "duplicate", message: "Entrega cerrada; no se modificará.", customer: customer)
          next
        end
        if found && found.stop.status == "skipped"
          row.update!(status: "duplicate", message: "Visita omitida; no se reactivará ni modificará.", customer: customer)
          next
        end
        attrs = delivery_attributes(data)
        if found && attrs.all? { |field, value| found.public_send(field) == value }
          row.update!(status: "duplicate", message: "Ya importada sin cambios.", customer: customer, delivery: found)
          next
        end
        if found && found.stop.delivery_route && found.stop.delivery_route.status != "draft"
          row.update!(status: "conflict", message: "La ruta ya fue publicada; no se puede cambiar esta entrega.", customer: customer)
          next
        end
        if found
          status = row.update_existing? ? "update" : "conflict"
          message = row.update_existing? ? "Actualización pendiente autorizada." : "Hay cambios: revisá y autorizá la actualización."
        else
          status = "ready"
          message = customer.location_status == "confirmed" && customer.located? ? "Lista para importar." : "Se importará; revisá el domicilio antes de publicar."
        end
        row.update!(status: status, message: message, customer: customer, delivery: found)
      end
      rows
    end

    def attributes_for(data)
      delivery_attributes(data.transform_values { |value| value.to_s.strip })
    end

    def date_for(raw)
      parse_date(raw)
    end

    private

    def parse_date(raw)
      return nil if raw.blank?
      text = raw.to_s.strip
      case text
      when /\A\d{4}-\d{2}-\d{2}\z/ then Date.iso8601(text)
      when /\A\d{2}\/\d{2}\/\d{4}\z/ then Date.strptime(text, "%d/%m/%Y")
      end
    rescue Date::Error
      nil
    end

    def decimal(raw)
      return nil if raw.blank?
      text = raw.to_s.strip.delete("$ ")
      text = text.delete(".") if text.match?(/\A\d{1,3}(?:\.\d{3})+\z/)
      text = text.delete(".").tr(",", ".") if text.include?(".") && text.include?(",")
      text = text.tr(",", ".")
      return nil unless text.match?(/\A\d+(?:\.\d{1,2})?\z/)
      BigDecimal(text)
    end

    def validate_data(data, customer)
      return "Cliente no encontrado. Elegí uno de esta empresa o cargá su código externo." unless customer
      return "Fecha inválida. Usá DD/MM/AAAA o AAAA-MM-DD." unless parse_date(data["scheduled_date"])
      return "Indicá código de entrega o remito." if data["external_code"].blank? && data["remito_number"].blank?
      return "Código o remito demasiado largo (máximo 120 caracteres)." if %w[external_code remito_number].any? { |field| data[field].to_s.length > 120 }
      return "Código o remito contiene caracteres de control." if %w[external_code customer_code remito_number].any? { |field| data[field].to_s.match?(/[[:cntrl:]]/) }
      return "Bultos inválidos: usá un entero mayor o igual a cero." if data["packages_count"].present? && !data["packages_count"].to_s.match?(/\A\d+\z/)
      return "La cantidad de bultos es demasiado grande." if data["packages_count"].to_i > 1_000_000
      %w[weight_kg amount_to_collect].each do |field|
        return "#{field == 'weight_kg' ? 'Peso' : 'Importe'} inválido." if data[field].present? && decimal(data[field]).nil?
      end
      weight = decimal(data["weight_kg"])
      amount = decimal(data["amount_to_collect"])
      return "Peso demasiado grande." if weight && weight > 99_999_999.99
      return "Importe demasiado grande." if amount && amount > 9_999_999_999.99
      start_time = data["window_start"].presence
      end_time = data["window_end"].presence
      if start_time.present? || end_time.present?
        return "Completá ambos extremos de la ventana horaria (HH:MM)." unless start_time.to_s.match?(/\A(?:[01]\d|2[0-3]):[0-5]\d\z/) && end_time.to_s.match?(/\A(?:[01]\d|2[0-3]):[0-5]\d\z/) && end_time > start_time
      end
      nil
    end

    def delivery_attributes(data)
      {
        external_code: data["external_code"].presence,
        remito_number: data["remito_number"].presence,
        packages_count: data["packages_count"].to_i,
        weight_kg: decimal(data["weight_kg"]),
        amount_to_collect: decimal(data["amount_to_collect"]),
        notes: data["notes"].presence,
        window_start: data["window_start"].presence,
        window_end: data["window_end"].presence
      }
    end
  end
end
