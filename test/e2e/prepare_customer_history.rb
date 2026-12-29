database = ActiveRecord::Base.connection_db_config.database
raise "Usá una base de test aislada" unless Rails.env.test? && database.match?(/\Arutahoy_test_[a-z0-9_]+\z/)

locality = Locality.find_or_create_by!(province_code: "AR-B", name: "Adrogué Historial") do |record|
  record.province_name = "Buenos Aires"
end
company = Company.find_or_create_by!(name: "Capturas Historial Aislado") do |record|
  record.province_name = "Buenos Aires"
  record.business_type = "water_delivery"
  record.water_price_20l = 6500
  record.water_price_12l = 3000
end
admin = company.users.find_or_create_by!(email_address: "capturas-historial@test.local") do |record|
  record.name = "Administración"
  record.password = "Password123!"
  record.role = "admin"
end
customer = company.customers.find_or_create_by!(name: "Ana de prueba") do |record|
  record.street = "Esteban Adrogué"
  record.street_number = "1050"
  record.locality = locality
  record.water_account_opening_known = true
end
unless company.stops.exists?(customer: customer)
  stop = company.stops.create!(customer: customer, scheduled_date: Date.current, status: "delivered", completed_at: Time.current)
  customer.water_account_entries.create!(company: company, stop: stop, actor: admin, kind: "sale", amount: 13_000)
  payment = customer.water_payments.create!(company: company, stop: stop, actor: admin, amount: 6500,
    method: "cash", status: "confirmed", source: "office", received_at: Time.current)
  customer.water_account_entries.create!(company: company, payment: payment, stop: stop, actor: admin, kind: "payment", amount: -6500)
  company.stops.create!(customer: customer, scheduled_date: Date.current - 7, status: "no_purchase", completed_at: 7.days.ago)
end
company.stops.find_or_create_by!(customer: customer, scheduled_date: Date.current - 14) do |stop|
  stop.status = "not_delivered"
  stop.completed_at = 14.days.ago
end
company.stops.find_or_create_by!(customer: customer, scheduled_date: Date.current - 21) do |stop|
  stop.status = "rescheduled"
  stop.rescheduled_to_date = Date.current - 20
  stop.completed_at = 21.days.ago
end
type = company.returnable_container_types.find_by(historical_key: "water_20l") ||
  company.returnable_container_types.create!(name: "Bidón 20 L", historical_key: "water_20l")
unless customer.water_container_movements.exists?(returnable_container_type: type)
  ContainerBalances::SetBalance.call(customer: customer, type: type, quantity: 2, actor: admin,
    reason: "Conteo físico inicial de prueba")
end

empty = company.customers.find_or_create_by!(name: "Sin historial") do |record|
  record.street = "Belgrano"
  record.locality = locality
  record.water_account_opening_known = true
end
credit = company.customers.find_or_create_by!(name: "Con saldo a favor") do |record|
  record.street = "Alsina"
  record.locality = locality
  record.water_account_opening_known = true
end
credit.water_account_entries.create!(company: company, actor: admin, kind: "opening", amount: -750) unless credit.water_account_entries.exists?
unknown = company.customers.find_or_create_by!(name: "Saldo inicial desconocido") do |record|
  record.street = "Rivadavia"
  record.locality = locality
  record.water_account_opening_known = false
end
many = company.customers.find_or_create_by!(name: "Historial extenso") do |record|
  record.street = "Sarmiento"
  record.locality = locality
  record.water_account_opening_known = true
end
if many.stops.count < 203
  company.stops.transaction do
    203.times do |i|
      company.stops.find_or_create_by!(customer: many, scheduled_date: Date.current - i.days) { |stop| stop.status = "no_purchase" }
    end
  end
end
transfer = company.customers.find_or_create_by!(name: "Transferencia pendiente") do |record|
  record.street = "Brown"
  record.locality = locality
  record.water_account_opening_known = true
end
transfer.water_account_entries.create!(company: company, actor: admin, kind: "opening", amount: 1000) unless transfer.water_account_entries.exists?
transfer.water_payments.create!(company: company, actor: admin, amount: 400, method: "transfer", status: "pending",
  source: "office", received_at: Time.current) unless transfer.water_payments.exists?
adjusted = company.customers.find_or_create_by!(name: "Cuenta ajustada") do |record|
  record.street = "Italia"
  record.locality = locality
  record.water_account_opening_known = true
end
unless adjusted.water_account_entries.exists?
  adjusted.water_account_entries.create!(company: company, actor: admin, kind: "opening", amount: 100)
  adjusted.water_account_entries.create!(company: company, actor: admin, kind: "adjustment", amount: 50, reason: "Cargo administrativo de prueba")
  adjusted.water_account_entries.create!(company: company, actor: admin, kind: "reversal", amount: -50, reason: "Anulación de cargo de prueba")
end
other = Company.find_or_create_by!(name: "Capturas Otra Empresa") do |record|
  record.province_name = "Buenos Aires"
  record.business_type = "water_delivery"
  record.water_price_20l = 6500
  record.water_price_12l = 3000
end
private_customer = other.customers.find_or_create_by!(name: "Cliente privado") do |record|
  record.street = "Mitre"
  record.locality = locality
end
cases = { main: customer.id, empty: empty.id, credit: credit.id, unknown: unknown.id, many: many.id,
  transfer: transfer.id, adjusted: adjusted.id, private_customer: private_customer.id }
File.write(Rails.root.join("tmp", "historial-e2e-cases.json"), JSON.generate(cases))
puts "Casos Playwright preparados en base aislada: #{cases.size}"
