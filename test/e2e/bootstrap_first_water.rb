database = ActiveRecord::Base.connection_db_config.database
raise "Usá una base de test aislada" unless Rails.env.test? && database.match?(/\Arutahoy_test_[a-z0-9_]+\z/)

%w[Morón Haedo Castelar Ituzaingó].each_with_index do |name, index|
  Locality.find_or_create_by!(province_code: "AR-B", name: name) do |locality|
    locality.province_name = "Buenos Aires"
    locality.latitude = -34.65 + index * 0.01
    locality.longitude = -58.62 - index * 0.01
  end
end
User.find_or_create_by!(email_address: "soporte-primera-agua@test.local") do |user|
  user.name = "Soporte ficticio"
  user.password = "Password123!"
  user.role = "super_admin"
end
puts "Base aislada lista para crear la distribuidora desde Super Admin"
