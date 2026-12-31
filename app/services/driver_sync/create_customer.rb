module DriverSync
  class CreateCustomer
    class InvalidCustomer < StandardError; end
    class PotentialDuplicate < InvalidCustomer
      attr_reader :customer_ids

      def initialize(customer_ids)
        @customer_ids = customer_ids
        super("Hay clientes parecidos. Elegí uno existente o confirmá que se trata de una persona distinta.")
      end
    end

    def initialize(company:, user:, sync_operation:, payload:)
      @company, @user, @sync_operation, @payload = company, user, sync_operation, payload
    end

    def call
      unless @company.water_delivery? && @company.driver_customer_creation_enabled? && @user.driver? && @user.active?
        raise InvalidCustomer, "El alta de clientes no está habilitada para este repartidor."
      end
      name = @payload["name"].to_s.strip
      street = @payload["street"].to_s.strip
      raise InvalidCustomer, "Completá el domicilio." if street.blank?
      locality = @company.service_localities.find_by(id: @payload["locality_id"])
      raise InvalidCustomer, "Elegí una localidad habilitada por la empresa." unless locality
      @company.lock!
      matches = possible_duplicates(street, locality)
      raise PotentialDuplicate, matches if matches.any? && @payload["duplicate_confirmed"] != true
      latitude, longitude = coordinates

      customer = @company.customers.create!(name: name, street: street,
        street_number: @payload["street_number"].to_s.strip.presence,
        locality: locality, phone: @payload["phone"].to_s.strip.presence,
        address_details: @payload["address_details"].to_s.strip.presence,
        notes: @payload["notes"].to_s.strip.presence, created_by: @user, active: true,
        latitude: latitude, longitude: longitude,
        location_status: latitude ? "confirmed" : "unlocated",
        location_manually_confirmed: latitude.present?,
        location_confirmed_at: latitude ? Time.current : nil,
        water_account_opening_known: true)
      @sync_operation.customer = customer
      @sync_operation.status = "applied"
      customer
    end

    private

    def possible_duplicates(street, locality)
      phone = @payload["phone"].to_s.gsub(/\D/, "")
      phone = "-" if phone.length < 6
      @company.customers.active.where(
        "regexp_replace(COALESCE(phone, ''), '[^0-9]', '', 'g') = :phone OR " \
          "(lower(street) = lower(:street) AND coalesce(street_number, '') = :number AND locality_id = :locality_id)",
        phone: phone, street: street, number: @payload["street_number"].to_s.strip, locality_id: locality.id
      ).limit(8).pluck(:id)
    end

    def coordinates
      latitude, longitude = @payload.values_at("latitude", "longitude")
      return [ nil, nil ] if latitude.blank? && longitude.blank?
      raise InvalidCustomer, "La ubicación debe tener latitud y longitud." if latitude.blank? || longitude.blank?
      return [ nil, nil ] if @payload["gps_accuracy_meters"].blank?
      accuracy = Float(@payload["gps_accuracy_meters"])
      return [ nil, nil ] unless accuracy.finite? && accuracy.positive? && accuracy <= 15
      lat, lon = BigDecimal(latitude.to_s), BigDecimal(longitude.to_s)
      raise InvalidCustomer, "La ubicación no es válida." unless lat.finite? && lon.finite? && lat.between?(-90, 90) && lon.between?(-180, 180)
      [ lat, lon ]
    rescue ArgumentError, TypeError
      raise InvalidCustomer, "La ubicación no es válida."
    end
  end
end
