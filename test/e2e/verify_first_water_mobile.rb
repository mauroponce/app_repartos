database = ActiveRecord::Base.connection_db_config.database
raise "Usá una base de test aislada" unless Rails.env.test? && database.match?(/\Arutahoy_test_[a-z0-9_]+\z/)

company = Company.find_by!(name: "Distribuidora Ficticia Primera Agua")
expected = {
  "Cliente ficticio 009" => [ "delivered", 4500, 4500 ],
  "Cliente ficticio 029" => [ "delivered", 4400, 2200 ],
  "Cliente ficticio 049" => [ "not_delivered", 0, 0 ]
}
expected.each do |name, (status, sale, cash)|
  stop = company.stops.find_by!(customer: company.customers.find_by!(name: name))
  raise "Cierre de #{name}" unless stop.status == status && stop.water_account_entries.where(kind: "sale").sum(:amount) == sale &&
    stop.water_payments.where(method: "cash", status: "confirmed").sum(:amount) == cash
  raise "Sincronización duplicada de #{name}" unless company.sync_operations.where(stop: stop, action: "close_stop", status: "applied").count == 1
end
customer = company.customers.find_by!(name: "Cliente ficticio 029")
raise "Transferencia pendiente" unless customer.water_payments.where(method: "transfer", status: "pending").sum(:amount) == 2200
raise "Envases" unless customer.water_container_movements.where.not(stop_id: nil).sum(:delta) == 6
puts "Tres cierres móviles verificados: ventas $8900, efectivo $6700, transferencia pendiente $2200, envases netos +6, sin duplicados"
