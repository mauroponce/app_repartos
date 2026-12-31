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

  def compact_water_product_name(name)
    name.sub(/\ABidón de agua de\s+/i, "Bidón ")
  end

  def water_planned_product_lines(stop)
    stop.stop_product_lines.filter_map do |line|
      next unless line.planned_quantity.positive? && (line.operational? || line.requested? || stop.dynamic_delivery_required?)

      "#{line.planned_quantity} x #{compact_water_product_name(line.product_name)}"
    end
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

end
