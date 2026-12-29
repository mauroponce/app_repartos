database = ActiveRecord::Base.connection_db_config.database
raise "Usá una base de test aislada" unless Rails.env.test? && database.match?(/\Arutahoy_test_[a-z0-9_]+\z/)

company = Company.find_by!(name: "Distribuidora Ficticia Primera Agua")
order_customer = company.customers.find_by!(name: "Cliente ficticio 091")
order = company.stops.find_by!(customer: order_customer, scheduled_date: Date.current + 1.day)
raise "Pedido futuro" unless order.status == "pending" && order.stop_product_lines.sum(:planned_quantity) == 1

sale_customer = company.customers.find_by!(name: "Cliente ficticio 092")
sale = company.stops.find_by!(customer: sale_customer, scheduled_date: Date.current)
raise "Venta espontánea" unless sale.status == "delivered" && sale.stop_product_lines.sum(:delivered_quantity) == 1 &&
  sale.water_account_entries.where(kind: "sale").sum(:amount) == 5000 &&
  sale.water_payments.where(method: "cash", status: "confirmed").sum(:amount) == 5000

collection_customer = company.customers.find_by!(name: "Cliente ficticio 002")
raise "Cobranza independiente" unless collection_customer.water_account_entries.where(kind: "payment").sum(:amount) == -500 &&
  collection_customer.water_payments.where(method: "cash", status: "confirmed").sum(:amount) == 500
raise "Alta móvil" unless company.customers.where(name: "Cliente móvil ficticio 101").count == 1

%w[create_order create_sale collect_payment create_customer].each do |action|
  raise "Operación duplicada: #{action}" unless company.sync_operations.where(action: action, status: "applied").count == 1
end
puts "Comercio móvil verificado: pedido futuro 1 unidad, venta $5000, cobro independiente $500, alta de cliente; sin duplicados"
