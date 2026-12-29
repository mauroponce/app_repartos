module SuperAdmin
  class SupportCasesController < BaseController
    before_action :set_company

    def show
      @support_case = @company.support_cases.find(params[:id])
      @events = @support_case.events.order(:occurred_at, :id)
    end

    def create
      attrs = params.require(:support_case).permit(:title, :origin, :kind, :priority, :scope, :product_area,
        :company_contact_id, :related_case_id, :assignee_id, :request_key).to_h.symbolize_keys
      record = Support::Memory.create_case(company: @company, message: params.dig(:support_case, :message),
        actor: "admin", user: current_user, **attrs)
      redirect_to super_admin_company_support_case_path(@company, record), notice: "Caso registrado."
    rescue ActiveRecord::RecordInvalid, ArgumentError => e
      redirect_to super_admin_company_support_path(@company), alert: e.message
    end

    def update
      record = @company.support_cases.find(params[:id])
      data = params.require(:support_case).permit(:status, :kind, :priority, :scope, :product_area, :related_case_id, :company_contact_id, :assignee_id)
      Support::Memory.classify(record, actor: "admin", user: current_user, **data.except(:status).to_h.symbolize_keys)
      Support::Memory.change_status(record, status: data[:status], actor: "admin", user: current_user) if data[:status].present?
      redirect_to super_admin_company_support_case_path(@company, record), notice: "Estado actualizado."
    rescue ActiveRecord::RecordInvalid, ArgumentError => e
      redirect_to super_admin_company_support_case_path(@company, record), alert: e.message
    end

    private

    def set_company
      @company = Company.find(params[:company_id])
    end
  end
end
