module SuperAdmin
  class SupportController < BaseController
    before_action :set_company

    def show
      @cases = @company.support_cases.order(last_activity_at: :desc)
      @cases = @cases.where(kind: params[:kind]) if SupportCase::KINDS.include?(params[:kind])
      @cases = @cases.where(status: params[:status]) if SupportCase::STATUSES.include?(params[:status])
      @cases = @cases.where("opened_at >= ?", Date.iso8601(params[:from])) if params[:from].present?
      @cases = @cases.where("opened_at < ?", Date.iso8601(params[:to]) + 1.day) if params[:to].present?
      @cases = @cases.limit(50)
      @events = SupportCaseEvent.where(company: @company).order(occurred_at: :desc, id: :desc).limit(30)
      @audit_entries = @company.support_audit_entries.order(created_at: :desc, id: :desc).limit(15)
    rescue Date::Error
      redirect_to super_admin_company_support_path(@company), alert: "Fecha inválida."
    end

    def update
      @company.transaction do
        before = @company.support_summary
        @company.update!(support_summary: params.require(:company).permit(:support_summary)[:support_summary])
        @company.support_audit_entries.create!(actor: "admin", user: current_user, action: "update",
          record_type: "CompanySupportSummary", record_id: @company.id,
          changeset: { before: before, after: @company.support_summary }) if before != @company.support_summary
      end
      redirect_to super_admin_company_support_path(@company), notice: "Resumen actualizado."
    end

    private

    def set_company
      @company = Company.find(params[:company_id])
    end
  end
end
