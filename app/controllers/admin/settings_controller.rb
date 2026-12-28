module Admin
  class SettingsController < BaseController
    def show
      @company = current_company
      @provinces = Locality.provinces_list
      @localities = @company.province_localities
    end

    def update
      @company = current_company
      suggestions_were_enabled = @company.commercial_suggestions_enabled?
      if @company.water_delivery? && params.fetch(:company, {}).key?(:water_enabled)
        return head :unprocessable_entity
      end
      if @company.update(settings_params)
        RefreshCommercialOpportunitiesJob.perform_later(@company.id) if !suggestions_were_enabled && @company.commercial_suggestions_enabled?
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
        :default_departure_time, :default_service_minutes,
        *(current_company.water_delivery? ? [ *(current_company.water_catalog_only? ? [] : [ :water_20l_enabled, :water_12l_enabled, :water_price_20l, :water_price_12l ]),
          :driver_orders_enabled, :driver_spontaneous_sales_enabled, :driver_independent_collections_enabled,
          :driver_customer_creation_enabled, :driver_customer_recurrence_enabled, :commercial_suggestions_enabled,
          :commercial_min_purchases, :commercial_delay_multiplier, :load_control_mode,
          :report_email_enabled, :report_email_frequency, :report_email_hour,
          report_email_days: [], report_email_recipients: [] ] :
          [ :water_enabled, :water_price_20l, :water_price_12l ])
      )
      if permitted[:report_email_days]
        permitted[:report_email_days] = permitted[:report_email_days].reject(&:blank?).map(&:to_i).uniq
      end
      if permitted[:report_email_recipients]
        permitted[:report_email_recipients] = permitted[:report_email_recipients].reject(&:blank?).map(&:strip).uniq
      end
      permitted
    end
  end
end
