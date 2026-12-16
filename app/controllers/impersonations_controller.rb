class ImpersonationsController < ApplicationController
  def destroy
    if stop_impersonating!
      redirect_to super_admin_companies_path, notice: "Volviste a tu sesión de Super Admin."
    else
      redirect_to home_path_for(current_user), alert: "No hay una sesión de impersonación activa."
    end
  end
end
