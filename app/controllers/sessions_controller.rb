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
    throttle = LoginThrottle.for_attempt(email: email, ip: request.remote_ip)
    user = nil
    blocked = false
    throttle.with_lock do
      blocked = throttle.blocked?
      unless blocked
        candidate = User.find_by(email_address: email)
        if candidate&.authenticate(params[:password].to_s) && candidate.active? &&
            (candidate.super_admin? || candidate.company&.active?)
          user = candidate
          throttle.clear!
        else
          throttle.register_failure!
        end
      end
    end

    if user
      start_new_session_for(user)
      redirect_to session.delete(:return_to_after_authenticating) || home_path_for(user)
    else
      flash.now[:alert] = blocked ? "Demasiados intentos. Esperá 15 minutos antes de volver a ingresar." : "Email o contraseña incorrectos."
      render :new, status: blocked ? :too_many_requests : :unprocessable_entity
    end
  end

  def destroy
    terminate_session
    redirect_to login_path, notice: "Sesión cerrada."
  end
end
