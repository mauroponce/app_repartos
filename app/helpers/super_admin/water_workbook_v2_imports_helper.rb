module SuperAdmin::WaterWorkbookV2ImportsHelper
  FIELD_LABELS = {
    external_code: "Código", name: "Nombre", phone: "Teléfono", street: "Calle", street_number: "Altura",
    address_details: "Detalles del domicilio", notes: "Observaciones", locality_id: "Localidad",
    sale_unit: "Unidad de venta", price: "Precio", active: "Activo", historical_key: "Identidad histórica",
    containers_per_unit: "Envases por unidad", returnable_container_type_id: "Tipo de envase",
    returnable_container_type_code: "Código tipo de envase", usual_quantity: "Cantidad habitual",
    special_price: "Precio especial", amount: "Importe", known: "Apertura conocida", quantity: "Cantidad",
    weekday: "Día", usual_driver_id: "Repartidor", interval_weeks: "Frecuencia", starts_on: "Inicio",
    ends_on: "Fin", usual_order: "Orden habitual", time_window_mode: "Franja horaria", preferred_time: "Hora preferida",
    window_start: "Desde", window_end: "Hasta"
  }.freeze

  def water_review_values(values)
    values.filter_map do |key, value|
      label = FIELD_LABELS[key.to_sym]
      next unless label
      display = case value
      when nil then "No informado"
      when true then "Sí"
      when false then "No"
      else
        case key.to_sym
        when :locality_id then @review_localities[value]&.name || "No disponible"
        when :usual_driver_id then @review_drivers[value]&.name || "No disponible"
        when :returnable_container_type_id then @review_containers[value]&.name || "No disponible"
        when :sale_unit then { "unit" => "Unidad", "pack" => "Pack", "crate" => "Cajón" }.fetch(value, value)
        when :weekday then CustomerSchedule::WEEKDAYS.fetch(value, value)
        when :interval_weeks then CustomerSchedule::INTERVALS.fetch(value, value)
        when :time_window_mode then { "any" => "Sin horario", "morning" => "Mañana", "afternoon" => "Tarde", "preferred" => "Hora preferida", "window" => "Franja horaria" }.fetch(value, value)
        when :price, :special_price, :amount then number_to_currency(value, unit: "$", precision: 2)
        when :starts_on, :ends_on then value.respond_to?(:strftime) ? I18n.l(value) : value
        when :preferred_time, :window_start, :window_end then value.respond_to?(:strftime) ? value.strftime("%H:%M") : value
        else value
        end
      end
      "#{label}: #{display}"
    end.join(" · ")
  end

  def water_review_references(references)
    labels = { customer_code: "Cliente", product_code: "Producto", container_code: "Envase" }
    labels.filter_map { |key, label| "#{label}: #{references[key]}" if references[key].present? }.join(" · ")
  end
end
