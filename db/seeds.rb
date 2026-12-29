require "securerandom"

return if Rails.env.test?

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
