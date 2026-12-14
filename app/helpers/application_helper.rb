module ApplicationHelper
  def quantity_text(quantity)
    quantity.nil? ? "Sin registrar" : number_with_precision(quantity, precision: 3, strip_insignificant_zeros: true, delimiter: ".", separator: ",")
  end

  def quantity_unit(unit, quantity)
    label = DeliveryUnits::LABELS.fetch(unit, unit.to_s)
    return label if !DeliveryUnits::LABELS.key?(unit) || quantity.nil? || quantity.to_d == 1

    unit == "unit" ? "unidades" : "#{label}s"
  end

  def sortable_column(label, column, path, filters, frame: nil)
    current = @sort == column
    next_direction = current && @direction == "asc" ? "desc" : "asc"
    aria_sort = current ? (@direction == "asc" ? "ascending" : "descending") : nil
    link_data = frame ? { turbo_frame: frame, action: "click->product-filter#sort", sort: column, direction: next_direction } : {}
    content_tag(:th, scope: "col", aria: { sort: aria_sort }) do
      link_to(path.call(filters.merge(sort: column, direction: next_direction)), data: link_data, class: "sort-link") do
        safe_join([ label, content_tag(:span, current ? (@direction == "asc" ? " ↑" : " ↓") : " ↕", aria: { hidden: true }) ])
      end
    end
  end

  def product_options(products)
    products.map { |product| [ product.name + (product.active? ? "" : " (inactivo)"), product.id, { "data-description" => product.name, "data-unit" => product.unit } ] }
  end

  def schedule_time(schedule)
    case schedule.time_preference
    when "morning" then "Por la mañana"
    when "afternoon" then "Por la tarde"
    when "preferred" then schedule.preferred_time ? "Preferido · #{schedule.preferred_time.strftime('%H:%M')}" : "Sin horario"
    when "window" then schedule.window_start && schedule.window_end ? "Ventana · #{schedule.window_start.strftime('%H:%M')}–#{schedule.window_end.strftime('%H:%M')}" : "Sin horario"
    else
      return "Preferido · #{schedule.preferred_time.strftime('%H:%M')}" if schedule.preferred_time
      return "Ventana · #{schedule.window_start.strftime('%H:%M')}–#{schedule.window_end.strftime('%H:%M')}" if schedule.window_start && schedule.window_end
      "Sin horario"
    end
  end

  def delivery_order_status(order)
    { "pending" => "Pendiente", "assigned" => "Asignada a hoja", "completed" => "Completada", "needs_attention" => "Requiere intervención", "rescheduled" => "Reprogramada", "cancelled" => "Cancelada" }.fetch(order.display_status)
  end

  def fulfillment_label(order)
    return order.fulfillment_result == "full" ? "Visita realizada sin mercadería" : order.fulfillment_result == "none" ? "Visita sin realizar" : "Visita sin confirmar" if order.visit_kind?
    { "unrecorded" => "Sin confirmar", "unknown" => "Cantidades históricas incompletas", "full" => "Entrega completa", "partial" => "Entrega parcial", "none" => "Mercadería no entregada" }.fetch(order.fulfillment_result)
  end

  def merchandise_summary(order)
    return "Visita sin mercadería" if order.visit_kind?
    order.delivery_order_items.map { |item| "#{quantity_text(item.quantity)} #{quantity_unit(item.unit, item.quantity)} · #{item.description}" }.join("; ")
  end

  def operation_status(status)
    { "draft" => "Borrador", "assigned" => "Asignado", "in_progress" => "En curso", "completed" => "Completado", "needs_attention" => "Requiere atención", "cancelled" => "Cancelado", "pending" => "Pendiente", "not_attended" => "No atendido", "closed" => "Cerrado", "rescheduled" => "Reprogramado", "rejected" => "Rechazada" }.fetch(status)
  end

  def customer_location_data(customer, readonly: false)
    {
      controller: "location",
      location_readonly_value: readonly,
      location_latitude_value: customer.latitude,
      location_longitude_value: customer.longitude,
      location_photon_url_value: ENV["PHOTON_URL"].presence || "https://photon.komoot.io/api/",
      location_tiles_url_value: ENV["OSM_TILES_URL"].presence || "https://tile.openstreetmap.org/{z}/{x}/{y}.png"
    }
  end

  def icon(name, extra_class = nil)
    tag.svg(class: [ "ic", extra_class ], aria: { hidden: true }) do
      tag.use(href: "#i-#{name}")
    end
  end

  def initials(name)
    name.to_s.split.first(2).map { |word| word.first }.join.upcase
  end

  def customer_status(customer)
    customer.active? ? "Activo" : "Inactivo"
  end

  def role_name(user)
    { "administrator" => "Administración", "supervisor" => "Supervisión", "driver" => "Repartidor" }.fetch(user.role)
  end
end
