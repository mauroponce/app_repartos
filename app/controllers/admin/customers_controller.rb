module Admin
  class CustomersController < BaseController
    before_action :set_customer, only: %i[edit update]

    def index
      @query = params[:q].to_s.strip
      @location_filter = params[:location_status].to_s.strip
      @customers = current_company.customers
        .includes(:locality, :usual_driver, :customer_schedules)
        .search(@query)
        .order(:name)
      @customers = @customers.where(location_status: @location_filter) if Customer::LOCATION_STATUSES.include?(@location_filter)
    end

    def new
      @customer = current_company.customers.new(active: true, time_window_mode: "any")
      load_form_collections
      render layout: false if turbo_frame_request?
    end

    def create
      @customer = current_company.customers.new(customer_params)
      apply_location_flags(@customer)

      if @customer.save
        sync_schedules(@customer)
        redirect_to admin_customers_path, notice: "Cliente guardado correctamente."
      else
        load_form_collections
        render :new, status: :unprocessable_entity, layout: !turbo_frame_request?
      end
    end

    def edit
      load_form_collections
      render layout: false if turbo_frame_request?
    end

    def update
      @customer.assign_attributes(customer_params)
      apply_location_flags(@customer)

      if @customer.save
        sync_schedules(@customer)
        redirect_to admin_customers_path, notice: "Cliente actualizado."
      else
        load_form_collections
        render :edit, status: :unprocessable_entity, layout: !turbo_frame_request?
      end
    end

    # Consulta puntual a LocationIQ (solo al presionar "Buscar en el mapa")
    def geocode_lookup
      locality = current_company.service_localities.find_by(id: params[:locality_id])
      if params[:street].blank? || locality.blank?
        render json: { error: "Completá calle y localidad antes de buscar." }, status: :unprocessable_entity
        return
      end

      client = Geocoding::LocationiqClient.new
      unless client.configured?
        render json: { error: "LOCATIONIQ_API_KEY no configurada. Podés marcar el punto directo en el mapa." }, status: :service_unavailable
        return
      end

      candidates = client.search_address(
        street: params[:street],
        street_number: params[:street_number],
        locality: locality,
        limit: 5
      )

      render json: {
        candidates: candidates.map(&:to_h),
        locality_center: locality.coordinates
      }
    end

    private

    def set_customer
      @customer = current_company.customers.find(params[:id])
    end

    def load_form_collections
      @service_provinces = current_company.service_province_names
      selected = params[:customer_province].presence || @customer.locality&.province_name
      @province = @service_provinces.include?(selected) ? selected : current_company.province_name
      @localities = Locality.for_province(@province)
      @drivers = current_company.active_drivers
    end

    def customer_params
      params.require(:customer).permit(
        :name, :code, :phone, :street, :street_number, :address_details, :locality_id,
        :latitude, :longitude, :location_status, :location_manually_confirmed,
        :usual_driver_id, :zone_label,
        :time_window_mode, :preferred_time, :window_start, :window_end,
        :default_packages_count, :default_weight_kg, :notes, :active
      )
    end

    def apply_location_flags(customer)
      if customer.latitude.present? && customer.longitude.present?
        if ActiveModel::Type::Boolean.new.cast(params.dig(:customer, :location_manually_confirmed))
          customer.location_status = "confirmed"
          customer.location_manually_confirmed = true
          customer.location_confirmed_at ||= Time.current
        elsif customer.location_status == "unlocated"
          customer.location_status = "needs_review"
        end
      else
        customer.location_status = "unlocated"
        customer.location_manually_confirmed = false
        customer.location_confirmed_at = nil
      end
    end

    def sync_schedules(customer)
      return unless params.key?(:schedule_weekdays)

      selected_weekdays = Array(params[:schedule_weekdays]).map(&:to_i).select { |d| d.between?(1, 7) }.uniq
      interval = params[:schedule_interval_weeks].to_i == 2 ? 2 : 1
      starts_on = begin
        Date.parse(params[:schedule_starts_on].to_s)
      rescue ArgumentError
        Date.current
      end

      existing = customer.customer_schedules.index_by(&:weekday)
      selected_weekdays.each do |day|
        if (sched = existing[day])
          sched.update!(interval_weeks: interval, starts_on: starts_on, active: true)
        else
          customer.customer_schedules.create!(
            company: current_company,
            weekday: day,
            interval_weeks: interval,
            starts_on: starts_on,
            active: true
          )
        end
      end

      (existing.keys - selected_weekdays).each do |removed_day|
        existing[removed_day].update!(active: false)
      end
    end
  end
end
