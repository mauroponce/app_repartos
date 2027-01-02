class ProfilesController < ApplicationController
  before_action :require_admin_or_super_admin!
  layout "admin"

  def edit
  end

  def update
    submitted_password = profile_params[:password].to_s
    password_confirmation = profile_params[:password_confirmation].to_s

    if submitted_password.present? && !current_user.authenticate(params.dig(:user, :current_password).to_s)
      current_user.errors.add(:base, "La contraseña actual no es correcta.")
      render :edit, status: :unprocessable_entity
    elsif submitted_password.present? && submitted_password != password_confirmation
      current_user.errors.add(:password_confirmation, "no coincide con la nueva contraseña.")
      render :edit, status: :unprocessable_entity
    elsif current_user.update(profile_params)
      redirect_to edit_profile_path, notice: "Perfil actualizado."
    else
      render :edit, status: :unprocessable_entity
    end
  end

  private

  def require_admin_or_super_admin!
    redirect_to home_path_for(current_user), alert: "Acceso restringido." unless current_user&.admin? || current_user&.super_admin?
  end

  def profile_params
    permitted = params.require(:user).permit(:name, :email_address, :password, :password_confirmation)
    if permitted[:password].blank?
      permitted.delete(:password)
      permitted.delete(:password_confirmation)
    end
    permitted
  end
end
