namespace :demo do
  def require_demo_environment!
    return unless Rails.env.production?
    abort "Demo en producción requiere ALLOW_DEMO_IN_PRODUCTION=1." unless ENV["ALLOW_DEMO_IN_PRODUCTION"] == "1"
    abort "Demo denegada: esta base contiene empresas no demo." if Company.where(demo: false).exists?
  end

  desc "Crea una empresa ficticia opcional; requiere credenciales demo en variables de entorno"
  task prepare: :environment do
    require_demo_environment!
    company = Demo::Commercial.prepare!(
      admin_email: ENV.fetch("DEMO_ADMIN_EMAIL"),
      admin_password: ENV.fetch("DEMO_ADMIN_PASSWORD"),
      driver_password: ENV.fetch("DEMO_DRIVER_PASSWORD")
    )
    puts "Demo creada: empresa ##{company.id}; 5 vehículos, 5 choferes, 150 clientes y #{company.stops.count} visitas."
  end

  desc "Borra únicamente la empresa demo indicada; requiere DEMO_COMPANY_ID y DEMO_CONFIRMATION"
  task reset: :environment do
    require_demo_environment!
    company_id = ENV.fetch("DEMO_COMPANY_ID")
    Demo::Commercial.reset!(company_id: company_id, confirmation: ENV.fetch("DEMO_CONFIRMATION"))
    puts "Empresa demo ##{company_id} eliminada. Catálogo y otras empresas intactos."
  end

  desc "Genera una planilla CSV ficticia de 150 entregas para el día siguiente"
  task deliveries_sample: :environment do
    require_demo_environment!
    company = Company.find(ENV.fetch("DEMO_COMPANY_ID"))
    abort "La empresa indicada no es la demo aislada." unless company.demo? && company.name == Demo::Commercial::NAME
    date = ENV["DEMO_DELIVERY_DATE"].present? ? Date.iso8601(ENV["DEMO_DELIVERY_DATE"]) : Date.current + 1
    path = Rails.root.join("tmp", "entregas_demo_150_#{date.iso8601}.csv")
    Demo::DailyDeliveriesSample.generate!(company: company, date: date, path: path)
    puts "Planilla ficticia: #{path} (150 filas; dos requieren revisión)."
  end
end
