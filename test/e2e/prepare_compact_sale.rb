database = ActiveRecord::Base.connection_db_config.database
raise "Usá una base de test aislada" unless Rails.env.test? && database.match?(/\Arutahoy_test_[a-z0-9_]+\z/)

locality = Locality.find_or_create_by!(province_code: "AR-B", name: "Banfield") do |record|
  record.province_name = "Buenos Aires"
end
company = Company.find_or_create_by!(name: "Comercio visual") do |record|
  record.province_name = "Buenos Aires"
  record.business_type = "water_delivery"
  record.water_price_20l = 1000
  record.water_price_12l = 700
  record.driver_visit_only = false
end
driver = company.users.find_or_create_by!(email_address: "visual-commerce-driver@test.local") do |record|
  record.name = "Repartidor comercial"
  record.password = "Password123!"
  record.role = "driver"
end
customer = company.customers.find_or_create_by!(name: "Ana López", street: "Mitre", street_number: "1200", locality: locality)
route = company.delivery_routes.find_or_create_by!(scheduled_date: Date.current, driver: driver) do |record|
  record.status = "published"
end
company.stops.find_or_create_by!(customer: customer, delivery_route: route, scheduled_date: Date.current) do |stop|
  stop.position = 1
  stop.water_planned_20l = 2
  stop.water_unit_price_20l = 1000
  stop.water_unit_price_12l = 700
  stop.water_demand_confirmed = true
end

puts "Escenario comercial visual listo"
