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
      sale = if params[:confirmed_sale] == "1"
        { price: params[:contracted_monthly_price], currency: params[:contracted_currency], date: params[:contracted_on] }
      end
      PlatformProspectCompanyRegistration.new(prospect: @prospect, registration: @registration,
        admin: Current.platform_session.platform_admin, sale: sale).call!
      true
    rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid, PlatformCompanyRegistration::InvalidRegistration,
      PlatformProspectCompanyRegistration::AlreadyLinked,
      PlatformProspectCommercial::InvalidAction => error
      @registration.errors.add(:base, error.is_a?(ActiveRecord::RecordNotUnique) ? "Email, CUIT o empresa ya registrados." : error.message)
      false
    end
  end
end
