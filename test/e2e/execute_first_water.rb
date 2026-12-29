database = ActiveRecord::Base.connection_db_config.database
raise "Usá una base de test aislada" unless Rails.env.test? && database.match?(/\Arutahoy_test_[a-z0-9_]+\z/)

company = Company.find_by!(name: "Distribuidora Ficticia Primera Agua")
raise "Publicá las dos rutas antes de ejecutar" unless company.delivery_routes.where(status: %w[published in_progress]).count == 2
container_type = company.returnable_container_types.find_by!(name: "Bidón ficticio")
counts = Hash.new(0)
company.delivery_routes.where(status: %w[published in_progress]).order(:id).each do |route|
  route.stops.includes(:customer, :stop_product_lines).order(:position).each do |stop|
    next unless stop.status == "pending"
    number = stop.customer.external_code.delete_prefix("FIC-").to_i
    status = if number % 10 == 1 || number % 13 == 0
      "no_purchase"
    elsif number % 17 == 0
      "not_delivered"
    elsif number == 2
      "partially_delivered"
    else
      "delivered"
    end
    lines = stop.stop_product_lines.map do |line|
      delivered = status == "delivered" ? line.planned_quantity : status == "partially_delivered" ? 1 : 0
      pending = status == "partially_delivered" ? [ line.planned_quantity - delivered, 0 ].max : 0
      { product_id: line.product_id, delivered_quantity: delivered, pending_quantity: pending,
        unit_price: line.unit_price.to_s("F") }
    end
    sale = lines.sum { |line| line[:delivered_quantity] * BigDecimal(line[:unit_price]) }
    payments = if sale.zero? || number % 3 == 0 || stop.customer.water_account_balance.to_d.negative?
      {}
    elsif number % 4 == 0
      { transfer: sale.to_s("F") }
    else
      { cash: sale.to_s("F") }
    end
    payload = { stop_id: stop.id, payload_version: 3, water_visit_version: stop.water_visit_version,
      status: status, product_lines: lines, container_returns: (number == 6 ? [ { container_type_id: container_type.id, quantity: 1 } ] : []),
      payments: payments }
    payload[:rescheduled_to_date] = (stop.scheduled_date + 1.day).iso8601 if status == "partially_delivered"
    payload[:failure_reason] = "absent" if status == "not_delivered"
    payload[:transfer_reference] = "TRANSFERENCIA-FICTICIA-#{number}" if payments.key?(:transfer)
    if number == 53
      rejected = DriverSync::ProcessOperation.new(user: route.driver,
        params: { operation_id: SecureRandom.uuid, action: "close_stop",
          payload: payload.merge(payments: { cash: sale.to_s("F") }) }).call.operation
      raise "Se esperaba un cobro rechazado por saldo a favor" unless rejected.status == "rejected"
    end
    result = DriverSync::ProcessOperation.new(user: route.driver,
      params: { operation_id: SecureRandom.uuid, action: "close_stop", payload: payload }).call.operation
    raise "Visita #{stop.id} rechazada: #{result.status} #{result.error_message}" unless result.status == "applied"
    counts[status] += 1
  end
end
puts "Cierres confirmados en escenario ficticio: #{counts.inspect}; ventas #{company.water_account_entries.where(kind: 'sale').sum(:amount)}; cobros #{company.water_payments.where(status: 'confirmed').sum(:amount)}"
