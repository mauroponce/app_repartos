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
company.delivery_routes.find_or_create_by!(driver: driver, scheduled_date: Date.current) do |record|
  record.status = "published"
  record.departure_time = "08:00"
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
