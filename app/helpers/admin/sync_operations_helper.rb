module Admin::SyncOperationsHelper
  def sync_action_label(action)
    {
      "close_stop" => "Cierre de visita", "postpone_stop" => "Repaso", "start_route" => "Inicio de ruta",
      "finish_route" => "Fin de ruta", "create_order" => "Pedido", "create_sale" => "Venta espontánea",
      "collect_payment" => "Cobranza", "create_customer" => "Alta de cliente", "create_schedule" => "Recurrencia",
      "replenish_load" => "Movimiento de carga", "mark_commercial_opportunity" => "Sugerencia comercial"
    }.fetch(action, "Operación")
  end

  def closure_rows(water)
    rows = [ [ "Resultado de la visita", "status", :status ] ]
    if water
      rows += [ [ "Bidones entregados de 20 L", "water_delivered_20l", :number ], [ "Bidones entregados de 12 L", "water_delivered_12l", :number ],
        [ "Bidones pendientes de 20 L", "water_pending_20l", :number ], [ "Bidones pendientes de 12 L", "water_pending_12l", :number ],
        [ "Envases devueltos de 20 L", "water_returned_20l", :number ], [ "Envases devueltos de 12 L", "water_returned_12l", :number ],
        [ "Efectivo", "payments.cash", :money ], [ "Transferencias", "payments.transfer", :money ] ]
    else
      rows += [ [ "Cobro", "collected_amount", :money ], [ "Medio de pago", "payment_method", :payment ],
        [ "Bidones entregados de 20 L", "water_delivered_20l", :number ], [ "Bidones entregados de 12 L", "water_delivered_12l", :number ],
        [ "Envases devueltos de 20 L", "water_returned_20l", :number ], [ "Envases devueltos de 12 L", "water_returned_12l", :number ] ]
    end
    rows + [ [ "Fecha de reprogramación", "rescheduled_to_date", :date ], [ "Motivo de no entrega", "failure_reason", :failure ],
      [ "Persona que recibió", "receiver_name", :text ], [ "Referencia de transferencia", "transfer_reference", :text ],
      [ "Observaciones", "driver_notes", :text ], [ "Motivo de excepción de cobro", "collection_exception_reason", :text ],
      [ "Motivo de cobro excedente", "overpayment_reason", :text ] ]
  end

  def closure_value(operation, key)
    key.split(".").reduce(operation&.payload) { |value, part| value.is_a?(Hash) ? value[part] : nil }
  end

  def closure_comparable(value, type)
    return nil if value.nil? || value == ""
    return BigDecimal(value.to_s) if %i[number money].include?(type)
    value.to_s
  rescue ArgumentError
    value.to_s
  end

  def closure_display(value, type)
    return "Sin informar" if value.nil? || value == ""
    case type
    when :money
      number = BigDecimal(value.to_s)
      number_to_currency(number, unit: "$", separator: ",", delimiter: ".", precision: number.frac.zero? ? 0 : 2, format: "%u%n")
    when :date then Date.iso8601(value.to_s).strftime("%d/%m/%Y")
    when :status then { "no_purchase" => "Sin compra" }.fetch(value.to_s) { Stop::STATUS_LABELS.fetch(value.to_s, "Estado desconocido") }
    when :failure then Stop::FAILURE_REASONS.fetch(value.to_s, "Motivo desconocido")
    when :payment then Stop::PAYMENT_METHODS.fetch(value.to_s, "Medio desconocido")
    else value.to_s
    end
  rescue ArgumentError
    "Dato inválido"
  end
end
