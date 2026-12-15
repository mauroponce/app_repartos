# The approved HTML's fresh(true) and equip() scenario, installed as a separate
# tenant. Re-running leaves edits made in the demo intact.
class DemoV2Seeds
  DATE = Date.new(2026, 12, 14)
  ADMIN_EMAIL = "v2.admin@repartos.test"
  EMPTY_EMAIL = "v2.empty@repartos.test"
  DRIVER_NAMES = [ "Camila Acosta", "Lucas Giménez", "Marcos Díaz", "Florencia Molina",
    "Diego Fernández", "Julia Romero", "Martín Silva" ].freeze
  COLORS = %w[#2362d4 #04806e #8544bf #c35614 #c73366 #147c9e #53632a].freeze
  VEHICLES = [
    [ "Renault Kangoo", "AE 348 DL", "utility", 80, 38_400, "active" ],
    [ "Fiat Fiorino", "AF 562 MB", "utility", 60, 41_250, "active" ],
    [ "Mercedes-Benz Sprinter", "AC 793 LS", "van", 140, 28_310, "active" ],
    [ "Iveco Daily", "AG 185 RC", "truck", 200, 82_100, "active" ],
    [ "Peugeot Partner", "AD 621 GN", "utility", 75, 75_600, "shop" ]
  ].freeze
  PRODUCTS = [ "Agua mineral", "Gaseosa", "Harina", "Leche", "Pan de campo" ].freeze
  CUSTOMERS = [
    [ "Almacén San José", "Maipú 380", "Banfield", -34.7437, -58.3901, "morning" ],
    [ "Autoservicio del Barrio", "Alsina 420", "Banfield", -34.7496, -58.3962, "preferred" ],
    [ "Panadería San Martín", "French 215", "Banfield", -34.7433, -58.4027, "window" ],
    [ "Kiosco Central", "Vergara 1415", "Banfield", -34.7410, -58.3967, "none" ],
    [ "Casa del Sur", "Av. Hipólito Yrigoyen 8560", "Lomas de Zamora", -34.7585, -58.4076, "preferred" ],
    [ "Mercado Las Heras", "Laprida 302", "Lomas de Zamora", -34.7603, -58.4034, "morning" ],
    [ "Almacén Sol", "Italia 130", "Lomas de Zamora", -34.7594, -58.3982, "none" ],
    [ "Café Oliva", "Colombres 256", "Lomas de Zamora", -34.7645, -58.4058, "window" ],
    [ "Lima Market", "Meeks 1350", "Temperley", -34.7743, -58.4024, "preferred" ],
    [ "Panadería La Espiga", "Av. Almirante Brown 780", "Temperley", -34.7747, -58.3918, "window" ],
    [ "Distribuidora Paz", "Gral. Paz 212", "Temperley", -34.7816, -58.3999, "afternoon" ],
    [ "El Buen Pan", "Eva Perón 740", "Temperley", -34.7780, -58.3844, "none" ],
    [ "La Esquina", "Av. Espora 750", "Adrogué", -34.7976, -58.3906, "morning" ],
    [ "Almacén Sol", "Alsina 116", "Banfield", -34.7465, -58.3980, "preferred" ],
    [ "Despensa Roma", "Meeks 726", "Temperley", -34.7704, -58.4005, "window" ],
    [ "Bazar Luz", "Belgrano 148", "Banfield", -34.7509, -58.3990, "none" ],
    [ "Mercado Álvarez", "Mitre 701", "Adrogué", -34.7960, -58.3854, "none" ]
  ].freeze
  MONDAY_PACKAGES = [ 12, 8, 10, 6, 14, 10, 12, 8, 10, 10, 12, 8 ].freeze

  def self.install!
    existing = User.find_by(email_address: ADMIN_EMAIL)
    return existing.company if existing

    Company.transaction do
      company = Company.create!(name: "Distribuidora Sur", vehicles_enabled: true,
        capacity_control_enabled: true, work_schedule_enabled: true, reload_minutes: 15,
        depot_latitude: -34.7583, depot_longitude: -58.4148, routing_return_to_depot: true)
      company.users.create!(name: "Administración", role: :administrator,
        email_address: ADMIN_EMAIL, password: "Repartos-demo-2026")
      vehicles = VEHICLES.map do |name, plate, kind, capacity, mileage, status|
        company.vehicles.create!(name: name, license_plate: plate, kind: kind,
          package_capacity: capacity, mileage_km: mileage, status: status,
          notes: status == "shop" ? "Service programado" : nil)
      end
      DRIVER_NAMES.each_with_index do |name, index|
        preferred_vehicle_index = [ 0, 1, 2, 3, 0, nil, 4 ][index]
        driver = company.users.create!(name: name, role: :driver, phone: "11 5550 10#{20 + index}",
          email_address: "v2.driver.#{index}@example.test", display_color: COLORS[index],
          usual_vehicle: preferred_vehicle_index && vehicles[preferred_vehicle_index])
        (1..5).each do |weekday|
          next if index == 6 && weekday == 1
          starts = index == 4 ? 14 * 60 : index == 5 ? 7 * 60 : 8 * 60
          ends = index == 4 ? 21 * 60 : index == 5 ? 14 * 60 : 17 * 60
          company.driver_work_periods.create!(driver: driver, weekday: weekday,
            starts_at_minute: starts, ends_at_minute: ends)
        end
        if [ 2, 5 ].include?(index)
          company.driver_work_periods.create!(driver: driver, weekday: 6,
            starts_at_minute: 8 * 60, ends_at_minute: 13 * 60)
        end
      end
      products = PRODUCTS.map { |name| company.products.create!(name: name, unit: "box") }
      CUSTOMERS.each_with_index do |(name, address, city, latitude, longitude, preference), index|
        customer = company.customers.create!(name: name, address: address, city: city,
          latitude: latitude, longitude: longitude, location_verification: "manual",
          external_code: "C-#{101 + index}")
        days = []
        days << 1 if index < 12
        days << 3 if [ 0, 3, 12 ].include?(index)
        days << 4 if [ 5, 13 ].include?(index)
        days << 5 if [ 10, 14 ].include?(index)
        days << 2 if [ 6, 7 ].include?(index)
        days.each do |weekday|
          mode = weekday == 1 ? preference : weekday == 4 ? "preferred" : weekday == 5 ? "window" : "morning"
          mode = "none" if weekday == 3 && index == 3
          times = case mode
          when "preferred" then { preferred_time: index == 4 ? "11:15" : "10:30" }
          when "window" then { window_start: index == 7 ? "11:00" : index == 14 ? "18:00" : "07:00",
            window_end: index == 7 ? "13:00" : index == 14 ? "20:00" : "10:00" }
          else {}
          end
          packages = weekday == 1 ? MONDAY_PACKAGES[index] : [ 13, 14 ].include?(index) ? 5 : nil
          schedule = company.delivery_schedules.create!(customer: customer, weekday: weekday,
            starts_on: DATE, operation_kind: packages ? "pedido_semanal" : "visita_semanal", time_preference: mode,
            package_count: packages || 0, import_key: "v2-#{index}-#{weekday}", **times)
          if packages
            schedule.delivery_schedule_items.create!(company: company, product: products[index % products.size],
              description: products[index % products.size].name, quantity: packages, unit: "box", position: 0)
          end
        end
      end
      company
    end
  end

  def self.install_empty!
    existing = User.find_by(email_address: EMPTY_EMAIL)
    return existing.company if existing
    Company.transaction do
      company = Company.create!(name: "Mi empresa", vehicles_enabled: false)
      company.users.create!(name: "Administración", role: :administrator,
        email_address: EMPTY_EMAIL, password: "Repartos-demo-2026")
      company
    end
  end
end
