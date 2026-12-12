namespace :platform do
  desc "Carga prospectos comerciales sintéticos en desarrollo"
  task crm_demo: :environment do
    abort "Esta tarea solo está disponible en desarrollo." unless Rails.env.development?

    20.times do |index|
      name = "Distribuidora ficticia #{format('%02d', index + 1)}"
      next if PlatformProspect.exists?(name: name)

      PlatformProspect.create!(name: name, industry: %w[Alimentos Bebidas Ferretería].fetch(index % 3),
        locality: %w[Lanús Quilmes Burzaco].fetch(index % 3), province: "Buenos Aires",
        fleet_type: index.even? ? "own" : nil, vehicle_count: index.even? ? 3 + index % 8 : nil,
        daily_deliveries: index.even? ? 30 + index * 4 : nil, uses_excel: index.even? ? true : nil,
        status: PlatformProspect::STATUSES.fetch(index % 10), source: "Demo sintética")
    end
    puts "Prospectos sintéticos disponibles: #{PlatformProspect.where(source: 'Demo sintética').count}"
  end
end
