class SessionsController < ApplicationController
  allow_unauthenticated_access only: %i[new create root]
  layout "auth"

  def root
    if authenticated?
      redirect_to home_path_for(current_user)
    else
      redirect_to login_path
    end
  end

  def new
    redirect_to home_path_for(current_user) if authenticated?
  end

  def create
    email = params[:email_address].to_s.strip.downcase
    user = User.find_by(email_address: email)

    if user&.authenticate(params[:password].to_s)
      if !user.active?
        flash.now[:alert] = "Tu usuario está inactivo. Contactá a un administrador."
        render :new, status: :unprocessable_entity
      elsif !user.super_admin? && !user.company&.active?
        flash.now[:alert] = "La empresa se encuentra suspendida."
        render :new, status: :unprocessable_entity
      else
        start_new_session_for(user)
        redirect_to session.delete(:return_to_after_authenticating) || home_path_for(user)
      end
    else
      flash.now[:alert] = "Email o contraseña incorrectos."
      render :new, status: :unprocessable_entity
    end
  end

  def destroy
    terminate_session
    redirect_to login_path, notice: "Sesión cerrada."
  end
end
