database = ActiveRecord::Base.connection_db_config.database
raise "Usá una base de test aislada" unless Rails.env.test? && database.match?(/\Arutahoy_test_[a-z0-9_]+\z/)

company = Company.find_by!(name: "Distribuidora Ficticia Primera Agua")
raise "Clientes" unless company.customers.count == 100
raise "Repartidores y vehículos" unless company.drivers.count == 2 && company.vehicles.count == 2
raise "Recurrencias" unless company.customer_schedules.count == 90
raise "Rutas y rendiciones" unless company.delivery_routes.count == 2 && company.route_reconciliations.count == 2

stops = company.stops.where(scheduled_date: Time.current.in_time_zone(company.time_zone).to_date)
raise "Visitas" unless stops.count == 91 && stops.where.not(status: "pending").count == 90
raise "Cierre sin compra duplicado" unless stops.where(status: "no_purchase").count == 15
raise "Cuenta sin apertura conocida" unless company.customers.where(water_account_opening_known: false).count == 10

sales = company.water_account_entries.where(kind: "sale").sum(:amount)
delivered = company.stop_product_lines.where(operational: true).sum("delivered_quantity * unit_price")
raise "Ventas no coinciden con productos entregados" unless sales == delivered && sales == 326_500
entry_totals = company.water_account_entries.group(:kind).sum(:amount)
raise "Ecuación de cuenta corriente" unless entry_totals.fetch("opening") == 20_000 &&
  entry_totals.fetch("sale") == 326_500 && entry_totals.fetch("payment") == -134_400 &&
  entry_totals.values.sum == 212_100
known_ids = company.customers.where(water_account_opening_known: true).select(:id)
balances = company.water_account_entries.where(customer_id: known_ids).group(:customer_id).sum(:amount).values
debt = balances.sum { |balance| [ balance, 0 ].max }
credit = balances.sum { |balance| [ -balance, 0 ].max }
raise "Saldos de clientes" unless debt == 214_100 && credit == 2_000 && debt - credit == 212_100

cash = company.water_payments.where(method: "cash", status: "confirmed").sum(:amount)
pending_transfers = company.water_payments.where(method: "transfer", status: "pending").sum(:amount)
confirmed_transfers = company.water_payments.where(method: "transfer", status: "confirmed").sum(:amount)
raise "Cobros ficticios inesperados" unless cash == 129_400 &&
  pending_transfers + confirmed_transfers == 61_400 && confirmed_transfers.positive? && pending_transfers.positive?
raise "Efectivo no coincide con rendiciones" unless company.route_reconciliations.sum(:expected_cash) == cash
raise "Diferencia de caja" unless company.route_reconciliations.sum(:difference) == -500
raise "Jornada sin control de carga" unless company.route_reconciliations.all? { |row| row.load_snapshot == {} }
raise "Operaciones sin revisar" if company.sync_operations.where(status: %w[rejected conflict], resolved_at: nil).exists?
raise "IDs de sincronización duplicados" unless company.sync_operations.count == company.sync_operations.distinct.count(:operation_id)
raise "Envases por conciliar" unless company.water_container_movements.where(applied_to_balance: false).count == 6

puts "Escenario verificado: 100 clientes, 91 visitas, 90 cierres, ventas $#{sales.to_i}, cobros confirmados $#{(cash + confirmed_transfers).to_i}, deuda $#{debt.to_i}, crédito $#{credit.to_i}, transferencias pendientes $#{pending_transfers.to_i}, caja -$500, 6 movimientos de envases por conciliar"
