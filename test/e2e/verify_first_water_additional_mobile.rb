database = ActiveRecord::Base.connection_db_config.database
raise "Usá una base de test aislada" unless Rails.env.test? && database.match?(/\Arutahoy_test_[a-z0-9_]+\z/)

company = Company.find_by!(name: "Distribuidora Ficticia Primera Agua")
expected = {
  "Cliente ficticio 039" => [ "partially_delivered", 3000, 3000 ],
  "Cliente ficticio 059" => [ "no_purchase", 0, 0 ],
  "Cliente ficticio 069" => [ "rescheduled", 0, 0 ],
  "Cliente ficticio 079" => [ "no_purchase", 0, 0 ]
}
expected.each do |name, (status, sale, cash)|
  customer = company.customers.find_by!(name: name)
  stop = company.stops.find_by!(customer: customer, scheduled_date: Date.current)
  raise "Cierre de #{name}" unless stop.status == status && stop.water_account_entries.where(kind: "sale").sum(:amount) == sale &&
    stop.water_payments.where(method: "cash", status: "confirmed").sum(:amount) == cash
  raise "Sincronización duplicada de #{name}" unless company.sync_operations.where(stop: stop, action: "close_stop", status: "applied").count == 1
end
raise "Falta entrega pendiente" unless company.stops.exists?(customer: company.customers.find_by!(name: "Cliente ficticio 039"),
  scheduled_date: Date.current + 1.day, status: "pending")
raise "Falta visita reprogramada" unless company.stops.exists?(customer: company.customers.find_by!(name: "Cliente ficticio 069"),
  scheduled_date: Date.current + 1.day, status: "pending")
raise "Falta repaso" unless company.sync_operations.where(action: "postpone_stop", status: "applied",
  stop: company.stops.find_by!(customer: company.customers.find_by!(name: "Cliente ficticio 059"), scheduled_date: Date.current)).count == 1
puts "Cuatro cierres móviles verificados: venta parcial $3000, efectivo $3000, repaso, reprogramación y dos visitas sin compra; sin duplicados"
