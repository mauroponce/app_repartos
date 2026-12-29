database = ActiveRecord::Base.connection_db_config.database
raise "Usá una base de test aislada" unless Rails.env.test? && database.match?(/\Arutahoy_test_[a-z0-9_]+\z/)

company = Company.find_by!(name: "Distribuidora Ficticia Primera Agua")
raise "Importá primero los 100 clientes desde Super Admin" unless company.customers.count == 100 && company.customer_schedules.count.zero?
raise "Valores iniciales inesperados" unless company.water_delivery? && company.water_catalog_only? &&
  company.load_control_mode == "off" && company.default_departure_time == "08:00" &&
  company.default_service_minutes == 5 && company.driver_orders_enabled? &&
  company.driver_spontaneous_sales_enabled? && company.driver_independent_collections_enabled? &&
  company.driver_customer_creation_enabled? && !company.driver_customer_recurrence_enabled?

admin = company.admins.find_by!(email_address: "admin-primera-agua@test.local")
localities_by_name = Locality.where(province_code: "AR-B", name: %w[Morón Haedo Castelar Ituzaingó]).index_by(&:name)
localities = %w[Morón Haedo Castelar Ituzaingó].map { |name| localities_by_name[name] }
raise "Faltan localidades" unless localities.size == 4
products = company.products.order(:id).to_a
raise "Faltan productos creados desde la interfaz" unless products.size == 3

Company.transaction do
  vehicles = 2.times.map do |i|
    company.vehicles.create!(name: "Vehículo ficticio #{i + 1}", license_plate: "FIC#{i + 1}00", vehicle_type: "van")
  end
  drivers = 2.times.map do |i|
    company.users.create!(name: "Repartidor ficticio #{i + 1}",
      email_address: "repartidor#{i + 1}-primera-agua@test.local", password: "Password123!",
      role: "driver", usual_vehicle: vehicles[i])
  end
  type = company.returnable_container_types.create!(name: "Bidón ficticio")
  products.first.update!(returnable_container_type: type, containers_per_unit: 1)
  products.second.update!(returnable_container_type: type, containers_per_unit: 6)
  today = Time.current.in_time_zone(company.time_zone).to_date
  100.times do |i|
    locality = localities[i % localities.size]
    customer = company.customers.find_by!(external_code: "FIC-#{format('%03d', i + 1)}")
    raise "Cliente importado inesperado" unless customer.name == "Cliente ficticio #{format('%03d', i + 1)}" &&
      customer.street == "Calle ficticia #{i % 12 + 1}" && customer.locality == locality
    customer.update!(latitude: locality.latitude.to_f + (i % 10) * 0.0001,
      longitude: locality.longitude.to_f + (i % 10) * 0.0001,
      location_status: "needs_review", location_precision: "area",
      usual_driver: drivers[i % 2], water_account_opening_known: i % 10 != 0)
    customer.customer_products.create!(company: company, product: products[i % products.size], usual_quantity: i % 3 + 1)
    if i < 90
      company.customer_schedules.create!(customer: customer, weekday: today.cwday,
        interval_weeks: i < 70 ? 1 : 2, starts_on: today, usual_driver: drivers[i % 2],
        usual_order: i / 2 + 1)
    end
    if i % 10 == 1
      customer.water_account_entries.create!(company: company, actor: admin, kind: "opening", amount: 3000)
    elsif i % 10 == 2
      customer.water_account_entries.create!(company: company, actor: admin, kind: "opening", amount: -1000)
    end
    if i % 5 == 0
      ContainerBalances::SetBalance.call(customer: customer, type: type, quantity: i % 3 + 1,
        actor: admin, reason: "Conteo físico ficticio inicial")
    end
  end
end

puts "Escenario ficticio aislado: #{company.customers.count} clientes, #{company.drivers.count} repartidores, #{company.vehicles.count} vehículos, #{company.customer_schedules.count} recurrencias"
