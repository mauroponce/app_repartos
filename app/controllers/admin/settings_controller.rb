module Admin
  class SettingsController < BaseController
    def show
      @company = current_company
      @provinces = Locality.provinces_list
      @localities = @company.province_localities
    end

    def update
      @company = current_company
      return head :unprocessable_entity if @company.water_delivery? && params.fetch(:company, {}).key?(:water_enabled)

      @company.assign_attributes(settings_params)
      address_changed = @company.will_save_change_to_depot_street? || @company.will_save_change_to_depot_street_number? ||
        @company.will_save_change_to_depot_locality_id? || @company.will_save_change_to_province_name?
      old_coordinates = [ @company.attribute_in_database("depot_latitude"), @company.attribute_in_database("depot_longitude") ]
      if address_changed && old_coordinates.all?(&:present?) && @company.depot_coordinates == old_coordinates.map(&:to_f)
        @company.assign_attributes(depot_latitude: nil, depot_longitude: nil, depot_location_confirmed: false)
      end
      if @company.depot_coordinates.nil?
        @company.depot_location_confirmed = false
      end
      if @company.save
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
      permitted = params.require(:company).permit(
        :name, :province_name,
        :depot_street, :depot_street_number, :depot_locality_id,
        :depot_latitude, :depot_longitude, :depot_location_confirmed,
        *(current_company.water_delivery? ? [ :report_email_enabled, { report_email_recipients: [] } ] : []),
        *(current_company.water_catalog_only? ? [] : [ :water_price_20l, :water_price_12l ])
      )
      if permitted[:report_email_recipients]
        permitted[:report_email_recipients] = permitted[:report_email_recipients].reject(&:blank?).map(&:strip).uniq
      end
      if permitted.key?(:report_email_enabled) && !ActiveModel::Type::Boolean.new.cast(permitted[:report_email_enabled])
        permitted.delete(:report_email_recipients)
      end
      permitted
    end
  end
end
