# Uso exclusivo en una base de prueba aislada. No modifica la lógica de RutaHoy.
abort "Usá RAILS_ENV=test y una base rutahoy_test_*." unless Rails.env.test? && ActiveRecord::Base.connection_db_config.database.start_with?("rutahoy_test_")

profile = ENV.fetch("PROFILE", "general")
name = profile == "water" ? Demo::Commercial::WATER_NAME : Demo::Commercial::NAME
company = Company.find_by!(demo: true, name: name)

if profile == "water"
  company.customers.update_all(phone: nil)
  %w[Juan Martín Lucas].each_with_index do |driver_name, index|
    company.users.drivers.order(:id).offset(index).first!.update!(name: driver_name)
  end
  puts "Demo de agua personalizada: #{company.customers.count} clientes ficticios y tres repartidores."
else
types = [ "Almacén", "Despensa", "Fiambrería", "Café", "Autoservicio", "Panadería", "Mercado", "Kiosco" ]
names = [ "La Esquina", "El Encuentro", "Del Barrio", "Buen Día", "La Plaza", "El Puente", "Los Aromos", "Santa Rita", "La Estación", "El Molino" ]

company.customers.order(:id).each_with_index do |customer, index|
  customer.update!(name: "#{types[index % types.size]} #{names[(index / types.size) % names.size]} #{format('%02d', index / 80 + 1)}", phone: nil)
end

%w[Juan Martín Lucas David Rodrigo].each_with_index do |name, index|
  company.users.drivers.order(:id).offset(index).first!.update!(name: name)
end

# La jornada terminada muestra resultados diversos y una rendición consistente.
completed = company.delivery_routes.find_by!(status: "completed")
completed.vehicle.update!(capacity_packages: 200)
closed = completed.stops.order(:position).to_a
closed[7].update!(status: "not_delivered", collected_amount: nil, payment_method: nil,
  failure_reason: "closed", driver_notes: "Comercio cerrado")
closed[16].update!(status: "rescheduled", collected_amount: nil, payment_method: nil,
  rescheduled_to_date: completed.scheduled_date + 1, driver_notes: "Coordinar nueva entrega")

puts "Demo personalizada: #{company.customers.count} comercios ficticios, cinco repartidores identificados y jornada finalizada con resultados variados."
end
