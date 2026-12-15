class CompanySettingsController < ManagementController
  layout "admin_v2", only: %i[edit]
  before_action :require_administrator

  def edit
    @company = Current.company
    @v2_page = :settings
  end

  def update
    @company = Current.company
    @company.with_lock { @company.update!(params.expect(company: [ :name, :province, :time_zone ])) }
    redirect_to edit_company_settings_path, notice: "Datos de empresa actualizados.", status: :see_other
  rescue ActiveRecord::RecordInvalid
    render :edit, status: :unprocessable_entity
  end

  private

  def require_administrator
    render "errors/forbidden", layout: "authentication", status: :forbidden unless Current.user.administrator?
  end
end
