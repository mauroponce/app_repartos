module Admin
  class SettingsController < BaseController
    def show
      @company = current_company
      @provinces = Locality.provinces_list
      @localities = @company.province_localities
    end

    def update
      @company = current_company
      if @company.water_delivery? && params.fetch(:company, {}).key?(:water_enabled)
        return head :unprocessable_entity
      end
      if @company.update(settings_params)
        redirect_to admin_settings_path, notice: "Configuración guardada."
      else
        @provinces = Locality.provinces_list
        @localities = @company.province_localities
        render :show, status: :unprocessable_entity
      end
    end

    def geocode_depot
      locality = Locality.find_by(id: params[:locality_id])
      if params[:street].blank? || locality.blank?
        render json: { error: "Completá calle y localidad del depósito." }, status: :unprocessable_entity
        return
      end

      client = Geocoding::LocationiqClient.new
      unless client.configured?
        render json: { error: "LOCATIONIQ_API_KEY no configurada. Marcá el punto directo en el mapa." }, status: :service_unavailable
        return
      end

      candidates = client.search_address(
        street: params[:street],
        street_number: params[:street_number],
        locality: locality,
        limit: 5
      )
      render json: { candidates: candidates.map(&:to_h), locality_center: locality.coordinates }
    end

    def authorize_support
      if impersonating?
        redirect_to admin_settings_path, alert: "Sólo un administrador de la empresa puede autorizar soporte."
        return
      end
      SupportAccess.where(company: current_company, ended_at: nil).update_all(ended_at: Time.current)
      current_company.update!(support_allowed_until: 24.hours.from_now, support_authorized_by_id: current_user.id)
      redirect_to admin_settings_path, notice: "Acceso de soporte autorizado por 24 horas."
    end

    def revoke_support
      if impersonating?
        redirect_to admin_settings_path, alert: "Sólo un administrador de la empresa puede revocar soporte."
        return
      end
      SupportAccess.where(company: current_company, ended_at: nil).update_all(ended_at: Time.current)
      current_company.update!(support_allowed_until: nil, support_authorized_by_id: nil)
      redirect_to admin_settings_path, notice: "Acceso de soporte revocado."
    end

    private

    def settings_params
      params.require(:company).permit(
        :name, :province_name,
        :depot_street, :depot_street_number, :depot_locality_id,
        :depot_latitude, :depot_longitude, :depot_location_confirmed,
        :default_departure_time, :default_service_minutes, :return_to_depot,
        :use_vehicles, :enforce_capacity,
        *(current_company.water_delivery? ? [ :water_20l_enabled, :water_12l_enabled, :water_price_20l, :water_price_12l ] :
          [ :water_enabled, :water_price_20l, :water_price_12l ])
      )
    end
  end
end
