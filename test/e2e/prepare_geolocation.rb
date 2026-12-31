require "json"

database = ActiveRecord::Base.connection_db_config.database
raise "Usá una base de test aislada" unless Rails.env.test? && database.match?(/\Arutahoy_test_[a-z0-9_]+\z/)

locality = Locality.find_or_create_by!(province_code: "AR-B", name: "Banfield") do |record|
  record.province_name = "Buenos Aires"
  record.latitude = -34.7433
  record.longitude = -58.3958
end
company = Company.find_or_create_by!(name: "Distribuidora visual") do |record|
  record.province_name = "Buenos Aires"
  record.business_type = "water_delivery"
  record.depot_street = "Mitre"
  record.depot_street_number = "100"
  record.depot_locality = locality
  record.water_price_20l = 1000
  record.water_price_12l = 700
  record.driver_customer_creation_enabled = true
  record.driver_visit_only = true
end
company.update!(driver_customer_recurrence_enabled: true) unless company.driver_customer_recurrence_enabled?
company.users.find_or_create_by!(email_address: "visual-admin@test.local") do |record|
  record.name = "Administración visual"
  record.password = "Password123!"
  record.role = "admin"
end
driver = company.users.find_or_create_by!(email_address: "visual-driver@test.local") do |record|
  record.name = "Repartidor visual"
  record.password = "Password123!"
  record.role = "driver"
end
company.users.find_or_create_by!(email_address: "visual-driver-2@test.local") do |record|
  record.name = "Otra repartidora visual"
  record.password = "Password123!"
  record.role = "driver"
end
route = company.delivery_routes.find_or_create_by!(driver: driver, scheduled_date: Date.current) do |record|
  record.status = "published"
  record.departure_time = "08:00"
end

[ [ "Ana López", "Mitre", "1200" ], [ "María González", "Espora", "1250" ],
  [ "Carlos Fernández", "Belgrano", "1350" ] ].each_with_index do |(name, street, number), index|
  customer = company.customers.find_or_create_by!(name: name, street: street, street_number: number, locality: locality)
  if customer.location_status == "unlocated"
    customer.apply_location!(latitude: -34.7433 + index * 0.001, longitude: -58.3958 + index * 0.001,
      status: index == 2 ? "needs_review" : "confirmed", precision: index == 2 ? "street" : "house_number")
  end
  company.stops.find_or_create_by!(customer: customer, delivery_route: route, scheduled_date: Date.current) do |stop|
    stop.position = index + 1
  end
end

future_route = company.delivery_routes.find_or_create_by!(driver: driver, scheduled_date: Date.tomorrow) do |record|
  record.status = "published"
  record.departure_time = "08:00"
end
future_customer = company.customers.find_by!(name: "Ana López")
company.stops.find_or_create_by!(customer: future_customer, delivery_route: future_route, scheduled_date: Date.tomorrow) do |stop|
  stop.position = 1
end

def signed_location(company, locality, street, number, status, precision, latitude, longitude)
  candidate = Geocoding::LocationiqClient::Candidate.new(latitude: latitude, longitude: longitude,
    location_status: status, precision: precision, precise: status == "confirmed")
  Geocoding::LocationToken.issue(candidate: candidate, street: street, street_number: number,
    locality_id: locality.id, company_id: company.id)
end

puts JSON.generate({
  company_id: company.id, locality_id: locality.id,
  exact_token: signed_location(company, locality, "Mitre", "100", "confirmed", "house_number", -34.744, -58.395),
  approximate_token: signed_location(company, locality, "Belgrano", "45", "needs_review", "street", -34.742, -58.397)
})
