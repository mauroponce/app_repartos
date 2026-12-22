module SuperAdmin
  class CompaniesController < BaseController
    before_action :set_company, only: %i[edit update toggle_active impersonate]

    def index
      @companies = Company.includes(:users).order(created_at: :desc)
      @provinces = Locality.provinces_list
    end

    def new
      @company = Company.new
      @provinces = Locality.provinces_list
    end

    def create
      if params.fetch(:company, {}).key?(:business_type) && ENV["WATER_DELIVERY_PROFILE_ENABLED"] != "1"
        return head :not_found
      end
      @company = Company.new(company_params)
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

      located = Companies::LocateDepot.call(@company)
      msg = [
        "Empresa creada.",
        (@created_admin && "Admin: #{@created_admin.email_address}. Entregá la clave por un canal privado."),
        (located ? "Depósito ubicado (pendiente de confirmar en Configuración)." : "No se pudo ubicar el depósito automáticamente: el admin debe marcarlo en Configuración.")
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

      @company.assign_attributes(company_params)
      address_changed = @company.depot_street_changed? || @company.depot_street_number_changed? || @company.depot_locality_id_changed?
      if address_changed
        @company.assign_attributes(depot_latitude: nil, depot_longitude: nil, depot_location_confirmed: false)
      end

      if @company.save(context: :onboarding)
        Companies::LocateDepot.call(@company) if address_changed
        redirect_to super_admin_companies_path, notice: "Empresa actualizada."
      else
        @provinces = Locality.provinces_list
        @admins = @company.admins.order(:name)
        render :edit, status: :unprocessable_entity
      end
    end

    def toggle_active
      @company.update!(active: !@company.active?)
      redirect_to super_admin_companies_path, notice: @company.active? ? "Empresa reactivada." : "Empresa desactivada."
    end

    def impersonate
      unless @company.support_allowed_until&.future?
        redirect_to super_admin_companies_path, alert: "La empresa debe autorizar el acceso de soporte desde Configuración."
        return
      end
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
      redirect_to admin_planning_path, notice: "Impersonando a #{admin.email_address}."
    end

    private

    def set_company
      @company = Company.find(params[:id])
    end

    def company_params
      # Los parámetros de ruteo (salida, min. por parada, retorno) se editan en Configuración.
      base = [ :name, :province_name, :depot_street, :depot_street_number, :depot_locality_id ]
      if action_name == "create" && ENV["WATER_DELIVERY_PROFILE_ENABLED"] == "1"
        base.concat([ :business_type, :water_20l_enabled, :water_12l_enabled, :water_price_20l, :water_price_12l ])
      end
      params.require(:company).permit(*base)
    end
  end
end
