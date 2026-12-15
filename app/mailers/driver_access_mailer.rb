class DriverAccessMailer < ApplicationMailer
  def invitation
    @driver = params.fetch(:driver)
    @url = edit_driver_access_url(token: @driver.generate_token_for(:driver_access))
    mail(to: @driver.email_address, subject: "Configurá tu acceso a RutaHoy")
  end
end
