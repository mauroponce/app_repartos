module TrackingHelper
  def water_amount(amount)
    return "Sin precio histórico" if amount.nil?

    number_to_currency(amount, unit: "$", separator: ",", delimiter: ".", precision: 2, strip_insignificant_zeros: true)
  end

  def water_effective_sale(stop)
    Water::OperationalProductSummary.new([ stop ]).delivered_value
  end

  def water_product_unit(unit)
    { "unit" => "unidad", "pack" => "pack", "crate" => "cajón" }.fetch(unit, unit)
  end

  def water_operational_lines(stop, quantity)
    stop.stop_product_lines.select { |line| line.operational? && line.public_send(quantity).positive? }
  end

  def water_visit_payment_totals(stop)
    payments = stop.water_payments
    {
      cash: payments.select { |payment| payment.method == "cash" && payment.source == "driver" && payment.status == "confirmed" }.sum(&:amount),
      transfer_confirmed: payments.select { |payment| payment.method == "transfer" && payment.source == "driver" && payment.status == "confirmed" }.sum(&:amount),
      transfer_pending: payments.select { |payment| payment.method == "transfer" && payment.source == "driver" && payment.status == "pending" }.sum(&:amount),
      office: payments.select { |payment| payment.source == "office" && payment.status == "confirmed" }.sum(&:amount)
    }
  end

  def reconciliation_state(route)
    stops = route.stops.reject { |stop| stop.status == "skipped" }
    reconciliation = route.route_reconciliation
    if route.company.water_delivery? && reconciliation
      return reconciliation.difference.to_d.zero? ? "Rendida sin diferencia" : "Rendida con diferencia de efectivo"
    end
    return "Requiere revisión" if reconciliation&.needs_review?(stops: stops)
    return "Rendida" if reconciliation
    return "Sin visitas" if stops.empty?
    return "Borrador" if route.status == "draft"
    return "Pendiente de rendición" if stops.all?(&:closed?)
    return "Pendiente de inicio" if route.status == "published" && stops.none?(&:closed?)

    "En reparto"
  end
end
