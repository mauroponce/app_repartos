class ProfilesController < ApplicationController
  before_action :require_admin_or_super_admin!
  layout "admin"

  def edit
  end

  def update
    if current_user.update(profile_params)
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
    params.require(:user).permit(:name, :email_address)
  end
end
