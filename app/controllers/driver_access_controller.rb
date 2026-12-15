class DriverAccessController < ApplicationController
  allow_unauthenticated_access only: %i[new create edit update]
  layout "authentication"
  before_action :private_link_response, only: %i[edit update]
  rate_limit to: 5, within: 15.minutes, only: :create,
    with: -> { redirect_to new_driver_access_path, notice: "Si el correo corresponde a un repartidor activo, recibirás un enlace." }

  def new
  end

  def create
    email = params[:email_address].to_s.strip.downcase
    if email.present? && (driver = User.driver.active.find_by(email_address: email))
      DriverAccessMailer.with(driver: driver).invitation.deliver_later
    end
    redirect_to new_driver_access_path, notice: "Si el correo corresponde a un repartidor activo, recibirás un enlace."
  end

  def edit
    load_driver
  end

  def update
    load_driver
    return if performed?

    valid_link = false
    saved = false
    @driver.with_lock do
      valid_link = User.find_by_token_for(:driver_access, @token)&.id == @driver.id
      saved = @driver.update(params.expect(driver: [ :password, :password_confirmation ])) if valid_link
    end
    unless valid_link
      return redirect_to new_driver_access_path, alert: "El enlace venció o ya se utilizó. Solicitá otro."
    end
    if saved
      start_new_session_for @driver
      redirect_to repartidor_root_path, notice: "Tu acceso está listo.", status: :see_other
    else
      render :edit, status: :unprocessable_entity
    end
  end

  private

  def private_link_response
    response.headers["Cache-Control"] = "private, no-store"
    response.headers["Referrer-Policy"] = "no-referrer"
  end

  def load_driver
    @token = params[:token].to_s
    @driver = User.find_by_token_for(:driver_access, @token)
    return if @driver&.driver? && @driver.active? && @driver.email_address.present?

    redirect_to new_driver_access_path, alert: "El enlace venció o ya se utilizó. Solicitá otro."
  end
end
