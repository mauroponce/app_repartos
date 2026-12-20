require "securerandom"

abort "db:seed solo está habilitado en development." unless Rails.env.development?

puts "Cargando catálogo oficial de localidades de Argentina (Georef AR)..."
result = Localities::Catalog.load!
puts "  -> #{result[:total]} localidades disponibles en #{result[:provinces]} provincias."

super_admin_email = ENV.fetch("SUPER_ADMIN_EMAIL", "mgp1989@gmail.com").strip.downcase
super_admin = User.find_by(email_address: super_admin_email)

if super_admin
  puts "Super Admin ya existe: #{super_admin.email_address}"
else
  generated_password = ENV["SUPER_ADMIN_PASSWORD"].presence || SecureRandom.base58(20)
  User.create!(
    name: "Super Admin",
    email_address: super_admin_email,
    password: generated_password,
    password_confirmation: generated_password,
    role: "super_admin",
    company: nil,
    active: true
  )
  puts "================================================================"
  puts "Super Admin inicial creado:"
  puts "  Email:    #{super_admin_email}"
  puts "  Password: #{generated_password}"
  puts "Guardá esta contraseña en un lugar seguro."
  puts "================================================================"
end

demo_password = ENV.fetch("DEMO_PASSWORD", "DemoRutaHoy2026!")
demo_companies = [
  { name: "Distribuidora Sur", domain: "distribuidorasur.com", localities: %w[06434010 0649001001 0649001004] },
  { name: "Distribuidora Norte", domain: "distribuidoranorte.com", localities: %w[06756010 0675601004 0686101006] }
]
streets = [ "San Martín", "Belgrano", "Mitre", "Sarmiento", "Rivadavia", "Moreno", "Alsina", "Lavalle", "Italia", "España" ]
goods = [ "Bebidas", "Alimentos secos", "Panificados", "Insumos gastronómicos" ]
driver_names = [ "Juan Pérez", "María Gómez", "Lucas Fernández", "Sofía Rodríguez", "Diego Martínez" ]

demo_companies.each do |config|
  Company.transaction do
    Company.where(name: config[:name]).find_each do |old_company|
      old_company.stops.destroy_all # Customer restringe el borrado mientras tenga visitas.
      old_company.destroy!
    end

    localities = config[:localities].map { |code| Locality.find_by!(georef_id: code) }
    depot = localities.first
    company = Company.create!(
      name: config[:name], province_name: "Buenos Aires",
      depot_street: "San Martín", depot_street_number: "1200", depot_locality: depot,
      depot_latitude: depot.latitude, depot_longitude: depot.longitude,
      depot_location_confirmed: true, default_departure_time: "08:00",
      default_service_minutes: 10, return_to_depot: true
    )

    company.users.create!(name: "Administración", email_address: "admin@#{config[:domain]}",
      password: demo_password, password_confirmation: demo_password, role: "admin")

    vehicles = 3.times.map do |index|
      company.vehicles.create!(name: "Utilitario #{index + 1}", license_plate: "#{config[:name].include?("Sur") ? "SUR" : "NOR"}#{index + 1}01",
        vehicle_type: "van", capacity_packages: 120, capacity_weight_kg: 800)
    end

    drivers = driver_names.each_with_index.map do |name, index|
      company.users.create!(name: name,
        email_address: "#{index.zero? ? "repartidor" : "repartidor#{index + 1}"}@#{config[:domain]}",
        password: demo_password, password_confirmation: demo_password, role: "driver",
        color: User::DRIVER_COLORS[index], usual_vehicle: vehicles[index])
    end

    Time.use_zone(company.time_zone) do
      today = Date.current
      last_day = today.next_month
      stops_by_date_and_driver = Hash.new { |hash, key| hash[key] = [] }

      100.times do |index|
        locality = localities[index % localities.size]
        # Coordenadas aproximadas de demo: visibles en el mapa, pendientes de revisión.
        latitude = locality.latitude.to_f + (((index * 7) % 19) - 9) * 0.0008
        longitude = locality.longitude.to_f + (((index * 11) % 19) - 9) * 0.0008
        driver_index = index % drivers.size
        customer = company.customers.create!(
          name: "Comercio #{format('%03d', index + 1)}", phone: "11#{format('%08d', 40_000_000 + index)}",
          street: streets[index % streets.size], street_number: (100 + index * 17).to_s,
          locality: locality, latitude: latitude, longitude: longitude,
          location_status: "needs_review", usual_driver: drivers[driver_index],
          default_packages_count: 2 + index % 5, default_weight_kg: 5 + index % 12,
          notes: index % 6 == 0 ? "Consultar antes de descargar" : nil
        )

        schedule = if index < 80
          company.customer_schedules.create!(customer: customer, weekday: index % 7 + 1,
            interval_weeks: 1, starts_on: today)
        end

        dates = if schedule
          (today..last_day).select { |date| schedule.occurs_on?(date) }
        else
          [ today + ((index - 80) * (last_day - today).to_i / 19) ]
        end

        dates.each do |date|
          stops_by_date_and_driver[[date, driver_index]] << {
            customer: customer, customer_schedule: schedule, scheduled_date: date,
            status: "pending", packages_count: customer.default_packages_count,
            weight_kg: customer.default_weight_kg, amount_to_collect: (3000 + index * 125),
            remito_number: "#{date.strftime('%Y%m%d')}-#{format('%03d', index + 1)}",
            merchandise_summary: goods[index % goods.size], notes: customer.notes
          }
        end
      end

      stops_by_date_and_driver.each do |(date, driver_index), stop_attributes|
        route = company.delivery_routes.create!(scheduled_date: date, driver: drivers[driver_index],
          vehicle: vehicles[driver_index], status: "published",
          published_at: Time.current, departure_time: company.default_departure_time)
        stop_attributes.each_with_index do |attributes, position|
          company.stops.create!(**attributes, delivery_route: route, position: position + 1)
        end
        route.recalculate_estimates!
      end

      puts "#{company.name}: 3 vehículos, 5 repartidores, 100 clientes, #{company.delivery_routes.count} rutas y #{company.stops.count} visitas (#{today} a #{last_day})."
    end
  end
end

puts "Demo: admin@distribuidorasur.com y repartidor@distribuidorasur.com | contraseña: #{demo_password}"
