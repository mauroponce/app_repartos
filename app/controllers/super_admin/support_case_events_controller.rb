module SuperAdmin
  class SupportCaseEventsController < BaseController
    def create
      company = Company.find(params[:company_id])
      record = company.support_cases.find(params[:case_id])
      data = params.require(:support_case_event).permit(:kind, :content, :reference, :operation_id)
      Support::Memory.add_event(record, kind: data[:kind], content: data[:content], reference: data[:reference],
        operation_id: data[:operation_id], actor: "admin", user: current_user)
      redirect_to super_admin_company_support_case_path(company, record), notice: "Intervención registrada."
    rescue ActiveRecord::RecordInvalid => e
      redirect_to super_admin_company_support_case_path(company, record), alert: e.record.errors.full_messages.to_sentence
    end
  end
end
