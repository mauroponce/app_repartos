class ExampleSwitchController < ManagementController
  def switch
    raise ActionController::RoutingError, "No disponible" if Rails.env.production?
    allowed = [ DemoV2Seeds::ADMIN_EMAIL, DemoV2Seeds::EMPTY_EMAIL ]
    raise ActionController::RoutingError, "No disponible" unless Current.user.email_address.in?(allowed)
    email = { "demo" => DemoV2Seeds::ADMIN_EMAIL, "empty" => DemoV2Seeds::EMPTY_EMAIL }.fetch(params[:sample]) do
      raise ActionController::BadRequest, "Ejemplo inválido"
    end
    target = User.find_by!(email_address: email)
    start_new_session_for(target)
    redirect_to email == DemoV2Seeds::ADMIN_EMAIL ? vehicles_path(date: DemoV2Seeds::DATE) : vehicles_path, status: :see_other
  end
end
