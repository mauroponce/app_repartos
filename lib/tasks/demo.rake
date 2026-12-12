namespace :demo do
  desc "Cargar escenario aislado de piloto (solo desarrollo; puntos sintéticos)"
  task pilot: :environment do
    company = DemoPilotSeeds.call
    puts "#{company.name}: #{company.customers.count} clientes, #{company.users.driver.count} repartidores, #{company.delivery_orders.count} entregas, #{company.delivery_runs.count} hojas."
  end

  namespace :pilot do
    desc "Validar con OSRM y guardar recorridos viales de las dos hojas sintéticas (solo desarrollo)"
    task prepare_routes: :environment do
      abort "Solo disponible en desarrollo" unless Rails.env.development?
      company = User.find_by!(email_address: DemoPilotSeeds::ADMIN_EMAIL).company
      count = DemoPilotRoutes.call(company: company)
      puts "#{count} recorridos OSRM nuevos; las hojas y visitas conservaron su estado."
    end
  end

  desc "Cargar onboarding demo (exclusivamente desarrollo, sin APIs externas)"
  task onboarding: :environment do
    abort "Los datos demo solo están habilitados en desarrollo." unless Rails.env.development?
    company = DemoOnboardingSeeds.call
    puts "#{company.name}: #{company.customers.count} clientes, #{company.products.count} productos, #{company.users.driver.count} repartidores, #{company.delivery_schedules.count} programaciones, #{company.delivery_orders.count} entregas, #{company.delivery_runs.count} hojas."
  end
end
