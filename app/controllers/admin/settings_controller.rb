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

    private

    def settings_params
      params.require(:company).permit(
        :name, :province_name,
        :depot_street, :depot_street_number, :depot_locality_id,
        :depot_latitude, :depot_longitude, :depot_location_confirmed,
        :default_departure_time, :default_service_minutes,
        *(current_company.water_delivery? ? [ :water_20l_enabled, :water_12l_enabled, :water_price_20l, :water_price_12l ] :
          [ :water_enabled, :water_price_20l, :water_price_12l ])
      )
    end
  end
end
