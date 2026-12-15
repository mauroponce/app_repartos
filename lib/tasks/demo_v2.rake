namespace :demo do
  desc "Crea el escenario v2 aprobado en una empresa local independiente"
  task v2: :environment do
    abort "La demo v2 solo se instala en desarrollo" unless Rails.env.development?
    company = DemoV2Seeds.install!
    DemoV2Seeds.install_empty!
    puts "Demo v2: empresa #{company.id}, #{company.customers.count} clientes, #{company.users.driver.count} conductores, #{company.vehicles.count} vehículos."
  end
end
