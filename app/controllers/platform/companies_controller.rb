module Platform
  class CompaniesController < BaseController
    def index
      @page = [ params[:page].to_i, 1 ].max
      @companies = Company.order(:name, :id).limit(50).offset((@page - 1) * 50)
    end

    def show
      @company = Company.find(params[:id])
    end

    def new
      @prospect = PlatformProspect.find_by(id: params[:prospect_id]) if params[:prospect_id].present?
      @registration = PlatformCompanyRegistration.new(name: @prospect&.name, province: @prospect&.province.presence || "Buenos Aires")
    end

    def create
      @prospect = PlatformProspect.find(params[:prospect_id]) if params[:prospect_id].present?
      @registration = PlatformCompanyRegistration.new(params.expect(registration: [ :name, :province, :time_zone, :administrator_name, :administrator_email, :password ]))
      if @prospect && params[:confirm_conversion] != "1"
        @registration.errors.add(:base, "Confirmá el alta de empresa desde este prospecto.")
        render :new, status: :unprocessable_entity
      elsif register_company
        redirect_to platform_company_path(@registration.company), notice: "Empresa y administrador creados correctamente.", status: :see_other
      else
        render :new, status: :unprocessable_entity
      end
    end

    private

    def register_company
      return @registration.save unless @prospect
      success = false
      @prospect.with_lock do
        if @prospect.company_id
          @registration.errors.add(:base, "El prospecto ya está vinculado a una empresa.")
        elsif @registration.save
          @prospect.actor = Current.platform_session.platform_admin
          sale = params[:confirmed_sale] == "1"
          @prospect.update!(company: @registration.company, status: sale ? "won" : @prospect.status, confirmed_sale: sale,
            contracted_monthly_price: params[:contracted_monthly_price].presence,
            contracted_currency: params[:contracted_currency].presence)
          @prospect.activities.create!(platform_admin: Current.platform_session.platform_admin, kind: "conversion",
            description: "Empresa #{@registration.company.name} creada desde el prospecto", occurred_at: Time.current)
          success = true
        end
      end
      success
    rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid
      @registration.errors.add(:base, "No se pudo completar el alta; revisá si la empresa ya existe.")
      false
    end
  end
end
