module SuperAdmin
  class CompaniesController < BaseController
    before_action :set_company, only: %i[edit update geocode_depot toggle_active impersonate]

    def index
      @companies = Company.includes(:users, :depot_locality).order(created_at: :desc)
      if params[:q].present?
        ids = Support::Memory.search(params[:q]).map { |match| match[:id] }
        @companies = @companies.where(id: ids)
      end
      @provinces = Locality.provinces_list
      company_ids = @companies.map(&:id)
      customer_counts = Customer.active.where(company_id: company_ids).group(:company_id).count
      schedule_counts = CustomerSchedule.active.joins(:customer)
        .where(company_id: company_ids, customers: { active: true }).group(:company_id).count
      unassigned_counts = CustomerSchedule.active.joins(:customer)
        .where(company_id: company_ids, customers: { active: true })
        .where(usual_driver_id: nil, customers: { usual_driver_id: nil }).group(:company_id).count
      @readiness_by_company = @companies.to_h do |company|
        missing = []
        missing << "depósito" if company.depot_street.blank? || company.depot_locality_id.blank?
        missing << "administrador" unless company.users.any? { |user| user.admin? && user.active? }
        missing << "repartidor" unless company.users.any? { |user| user.driver? && user.active? }
        missing << "clientes" if customer_counts[company.id].to_i.zero?
        missing << "días de visita" if schedule_counts[company.id].to_i.zero?
        unassigned = unassigned_counts[company.id].to_i
        missing << "repartidor habitual en #{unassigned} #{unassigned == 1 ? 'visita' : 'visitas'}" if unassigned.positive?
        [ company.id, missing ]
      end
      @unassigned_today = Stop.where(company_id: company_ids, scheduled_date: Time.current.in_time_zone(Company::BUENOS_AIRES_TIME_ZONE).to_date,
        delivery_route_id: nil, status: "pending").group(:company_id).count
      @unresolved_sync = SyncOperation.where(company_id: company_ids, status: %w[rejected conflict], resolved_at: nil)
        .group(:company_id).count
      @unconfirmed_reports = IntelligentReport.where(company_id: company_ids, sent_at: nil)
        .where.not(send_attempted_at: nil).group(:company_id).count
    end

    def new
      @company = Company.new
      @provinces = Locality.provinces_list
    end

    def create
      @company = Company.new(company_params)
      if @company.water_delivery?
        @company.water_catalog_only = true
        @company.dynamic_delivery_enabled = true
        @company.water_20l_enabled = false
        @company.water_12l_enabled = false
        @company.assign_attributes(
          driver_orders_enabled: true, driver_spontaneous_sales_enabled: true,
          driver_independent_collections_enabled: true, driver_customer_creation_enabled: true,
          driver_customer_recurrence_enabled: false, commercial_suggestions_enabled: true,
          load_control_mode: "off", commercial_min_purchases: 4,
          commercial_delay_multiplier: 1.5, default_departure_time: "08:00",
          default_service_minutes: 5, report_email_enabled: false,
          report_email_frequency: "daily", report_email_hour: 19,
          report_email_recipients: []
        )
      end
      @provinces = Locality.provinces_list
      admin_attrs = params.fetch(:admin, {}).permit(:name, :email_address, :password)

      ActiveRecord::Base.transaction do
        @company.save!(context: :onboarding)
        if admin_attrs[:email_address].present?
          generated_password = admin_attrs[:password].to_s
          if generated_password.length < 10
            @company.errors.add(:base, "La contraseña inicial debe tener al menos 10 caracteres")
            raise ActiveRecord::RecordInvalid.new(@company)
          end
          @created_admin = @company.users.create!(
            name: admin_attrs[:name].presence || "Admin #{@company.name}",
            email_address: admin_attrs[:email_address],
            password: generated_password,
            password_confirmation: generated_password,
            role: "admin",
            active: true
          )
        end
      end

      CompanyDepotGeocodingJob.perform_later(@company.id) if @company.depot_street.present? && @company.depot_locality_id.present?
      msg = [
        "Empresa creada.",
        (@created_admin && "Admin: #{@created_admin.email_address}. Entregá la clave por un canal privado.")
      ].compact.join(" ")
      redirect_to super_admin_companies_path, notice: msg
    rescue ActiveRecord::RecordInvalid => e
      flash.now[:alert] = e.record.errors.full_messages.to_sentence
      render :new, status: :unprocessable_entity
    end

    def edit
      @provinces = Locality.provinces_list
      @admins = @company.admins.order(:name)
    end

    def update
      return head :unprocessable_entity if params.fetch(:company, {}).key?(:business_type)

      logo_upload = params.dig(:company, :logo)
      logo_error = Companies::LogoUpload.validate(logo_upload)
      if logo_error
        @company.errors.add(:logo, logo_error)
        @provinces = Locality.provinces_list
        @admins = @company.admins.order(:name)
        return render :edit, status: :unprocessable_entity
      end

      requested = company_params
      old_suggestions_enabled = false
      address_changed = false
      new_location_selected = false
      saved = false
      @company.with_lock do
        old_suggestions_enabled = @company.commercial_suggestions_enabled?
        old_load_control_mode = @company.load_control_mode
        old_visit_only = @company.driver_visit_only?
        @company.assign_attributes(requested)
        verified = if (token = params[:geocoded_location_token].presence)
          Geocoding::LocationToken.read(token, street: @company.depot_street,
            street_number: @company.depot_street_number, locality_id: @company.depot_locality_id,
            company_id: @company.id)
        end
        @company.assign_attributes(depot_latitude: verified[:latitude], depot_longitude: verified[:longitude],
          depot_location_confirmed: verified[:status] == "confirmed",
          depot_location_manually_confirmed: false) if verified
        address_changed = @company.will_save_change_to_depot_street? || @company.will_save_change_to_depot_street_number? ||
          @company.will_save_change_to_depot_locality_id? || @company.will_save_change_to_province_name?
        previous_coordinates = [ @company.attribute_in_database("depot_latitude"), @company.attribute_in_database("depot_longitude") ]
        manual_position_changed = !verified && @company.depot_location_confirmed? && @company.depot_coordinates.present? &&
          @company.depot_coordinates != previous_coordinates.map(&:to_f)
        @company.depot_location_manually_confirmed = true if manual_position_changed
        new_location_selected = verified.present? || manual_position_changed
        if address_changed && !new_location_selected
          @company.assign_attributes(depot_latitude: nil, depot_longitude: nil, depot_location_confirmed: false,
            depot_location_manually_confirmed: false)
        end
        if @company.depot_coordinates.nil?
          @company.depot_location_confirmed = false
          @company.depot_location_manually_confirmed = false
        end

        if (@company.load_control_mode != old_load_control_mode || @company.driver_visit_only? != old_visit_only) && load_control_change_blocked?
          @company.errors.add(:base, "No se puede cambiar el modo de reparto con rutas operativas o pendientes de rendición, u operaciones sin conciliar. Coordiná el cambio antes de la próxima jornada.")
        else
          saved = @company.save(context: :onboarding)
        end
      end
      if saved
        if logo_upload.present?
          @company.with_lock { Companies::LogoUpload.attach!(@company, logo_upload) }
        elsif params.dig(:company, :remove_logo) == "1"
          @company.with_lock { @company.logo.purge_later if @company.logo.attached? }
        end
        RefreshCommercialOpportunitiesJob.perform_later(@company.id) if !old_suggestions_enabled && @company.commercial_suggestions_enabled?
        CompanyDepotGeocodingJob.perform_later(@company.id) if address_changed && !new_location_selected
        redirect_to super_admin_companies_path, notice: "Empresa actualizada."
      else
        @provinces = Locality.provinces_list
        @admins = @company.admins.order(:name)
        render :edit, status: :unprocessable_entity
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
      render json: { candidates: candidates.map { |candidate| candidate.to_h.merge(token: Geocoding::LocationToken.issue(
        candidate: candidate, street: params[:street], street_number: params[:street_number], locality_id: locality.id,
        company_id: @company.id)) }, locality_center: locality.coordinates }
    end

    def toggle_active
      @company.update!(active: !@company.active?)
      redirect_to super_admin_companies_path, notice: @company.active? ? "Empresa reactivada." : "Empresa desactivada."
    end

    def impersonate
      reason = params[:reason].to_s.strip
      if reason.blank?
        redirect_to super_admin_companies_path, alert: "Indicá el motivo del acceso de soporte."
        return
      end
      unless @company.active?
        redirect_to super_admin_companies_path, alert: "No podés impersonar una empresa suspendida."
        return
      end

      admin = @company.admins.where(active: true).order(:id).first
      unless admin
        redirect_to super_admin_companies_path, alert: "La empresa no tiene un administrador activo para impersonar."
        return
      end

      access = SupportAccess.create!(company: @company, super_admin: current_user,
        represented_user: admin, reason: reason, started_at: Time.current)
      impersonate_user!(admin, access: access)
      destination = params[:destination] == "customer_imports" ? admin_customer_imports_path : admin_planning_path
      redirect_to destination, notice: "Impersonando a #{admin.email_address}."
    end

    private

    def set_company
      @company = Company.find(params[:id])
    end

    def company_params
      base = [ :name, :province_name, :depot_street, :depot_street_number, :depot_locality_id ]
      if action_name == "create"
        base << :business_type
      else
        base.concat([ :driver_app_short_name, :depot_latitude, :depot_longitude, :depot_location_confirmed,
          :depot_location_manually_confirmed,
          :default_departure_time, :default_service_minutes ])
        if @company.water_delivery?
          base.concat([ :driver_visit_only, :driver_operation_mode, :driver_orders_enabled, :driver_spontaneous_sales_enabled,
            :driver_independent_collections_enabled, :driver_customer_creation_enabled,
            :driver_customer_recurrence_enabled, :load_control_mode,
            :commercial_suggestions_enabled, :commercial_min_purchases,
            :commercial_delay_multiplier, :report_email_enabled, :report_email_frequency, :report_email_hour ])
          base.concat([ :water_price_20l, :water_price_12l ]) unless @company.water_catalog_only?
          base << { report_email_days: [] }
          base << { report_email_recipients: [] }
        else
          base.concat([ :water_enabled, :water_price_20l, :water_price_12l ])
        end
      end
      permitted = params.require(:company).permit(*base)
      if permitted[:report_email_days]
        permitted[:report_email_days] = permitted[:report_email_days].reject(&:blank?).map(&:to_i).uniq
      end
      if permitted[:report_email_recipients]
        permitted[:report_email_recipients] = permitted[:report_email_recipients].reject(&:blank?).map(&:strip).uniq
      end
      if permitted.key?(:report_email_enabled) && !ActiveModel::Type::Boolean.new.cast(permitted[:report_email_enabled])
        permitted.delete(:report_email_recipients)
      end
      permitted
    end

    def load_control_change_blocked?
      routes = @company.delivery_routes.where(status: %w[published in_progress])
      pending_reconciliations = @company.delivery_routes.requiring_manual_reconciliation
      unresolved_operations = @company.sync_operations.where(status: %w[conflict rejected], resolved_at: nil)
      routes.exists? || pending_reconciliations.exists? || unresolved_operations.exists?
    end
  end
end
