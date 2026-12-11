require "digest"

module OperationImports
  # Business content is compared with the saved record at analysis and again
  # under the company lock at commit. Row numbers and catalog prices are not
  # part of the identity of an order.
  class Content
    def self.source(group)
      data = group.data
      items = group.rows.pluck(:data).filter_map do |row|
        next if data["tipo_pedido"] == "visita_semanal"
        [ Normalizer.key(row["nombre_producto"]), row["cantidad_producto"].to_i ]
      end.sort
      payload(data["cliente"], data["calle"], data["localidad"], data["repartidor"],
        data["tipo_pedido"], data["fecha_puntual"], data["dia_semana"],
        data["hora_desde"], data["hora_hasta"], data["hora_preferida"], data["orden_visita"], items)
    end

    def self.saved(record)
      schedule = record.is_a?(DeliverySchedule)
      items = (schedule ? record.delivery_schedule_items : record.delivery_order_items).includes(:product).map do |item|
        [ Normalizer.key(item.product&.name || item.description), item.quantity.to_i ]
      end.sort
      payload(record.customer.name, record.customer.address, record.customer.city, record.driver_profile&.name,
        schedule ? record.operation_kind : "pedido_puntual", schedule ? nil : record.scheduled_date&.iso8601,
        schedule ? record.weekday : nil, clock(record.window_start), clock(record.window_end), clock(record.preferred_time),
        schedule ? record.visit_order : nil, items)
    end

    def self.digest(payload)
      Digest::SHA256.hexdigest(JSON.generate(payload))
    end

    def self.payload(customer, street, city, driver, kind, date, weekday, start_time, end_time, preferred_time, visit_order, items)
      [ customer, street, city, driver ].map { |value| Normalizer.key(value) } +
        [ kind, date.to_s.presence, weekday.to_i.nonzero?, start_time.to_s.presence,
          end_time.to_s.presence, preferred_time.to_s.presence, visit_order.to_i.nonzero?, items ]
    end

    def self.clock(value)
      value&.strftime("%H:%M")
    end
  end
end
