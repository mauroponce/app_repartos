module Internal
  module Support
    class MemoryController < ActionController::API
      before_action :authenticate_token!
      rescue_from ActiveRecord::RecordNotFound, with: :not_found
      rescue_from ActiveRecord::RecordInvalid, ArgumentError, ActionController::ParameterMissing, with: :invalid_request

      def search
        render json: { matches: ::Support::Memory.search(params[:q]) }
      end

      def context
        render json: ::Support::Memory.context(company, query: params[:q])
      end

      def cases
        records = company.support_cases.order(last_activity_at: :desc).limit(50)
        render json: { cases: records.map { |record| ::Support::Memory.case_brief(record) } }
      end

      def summary
        company.transaction do
          before = company.support_summary
          company.update!(support_summary: params.fetch(:summary))
          company.support_audit_entries.create!(actor: "codex", action: "update", record_type: "CompanySupportSummary",
            record_id: company.id, changeset: { before: before, after: company.support_summary }) if before != company.support_summary
        end
        render json: { company_id: company.id, updated_at: company.updated_at }
      end

      def case_detail
        record = SupportCase.find(params[:id])
        render json: { case: record.as_json(only: %i[id company_id company_contact_id related_case_id title description kind origin priority status scope product_area opened_at last_activity_at resolved_at]),
          events: record.events.order(:occurred_at, :id).limit(100).as_json(only: %i[id kind actor content reference metadata occurred_at]) }
      end

      def create_case
        company = Company.find(params.require(:company_id))
        attrs = params.permit(:title, :origin, :kind, :priority, :scope, :product_area,
          :company_contact_id, :related_case_id, :assignee_id, :request_key).to_h.symbolize_keys
        record = ::Support::Memory.create_case(company: company, message: params.require(:message), actor: "codex", **attrs)
        render json: { id: record.id, company_id: company.id, status: record.status }, status: :created
      end

      def create_event
        record = SupportCase.find(params[:id])
        metadata = params[:metadata].is_a?(ActionController::Parameters) ? params[:metadata].to_unsafe_h : {}
        event = ::Support::Memory.add_event(record, kind: params.require(:kind), content: params.require(:content),
          actor: "codex", operation_id: params[:operation_id], reference: params[:reference], metadata: metadata)
        render json: { id: event.id, case_id: record.id, occurred_at: event.occurred_at }, status: :created
      end

      def status
        record = SupportCase.find(params[:id])
        ::Support::Memory.change_status(record, status: params.require(:status), actor: "codex")
        render json: { id: record.id, status: record.status }
      end

      def classify
        record = SupportCase.find(params[:id])
        attrs = params.permit(:kind, :priority, :scope, :product_area, :related_case_id, :company_contact_id, :assignee_id).to_h.symbolize_keys
        ::Support::Memory.classify(record, actor: "codex", **attrs)
        render json: ::Support::Memory.case_brief(record)
      end

      def solutions
        render json: { solutions: ::Support::Memory.reusable(params[:q]) }
      end

      private

      def company
        @company ||= Company.find(params[:company_id])
      end

      def authenticate_token!
        expected = ENV["RUTAHOY_SUPPORT_API_TOKEN"].to_s
        supplied = request.authorization.to_s.delete_prefix("Bearer ")
        valid = expected.bytesize >= 32 && supplied.bytesize == expected.bytesize &&
          ActiveSupport::SecurityUtils.secure_compare(supplied, expected)
        render json: { error: "Credencial de soporte ausente o inválida" }, status: :unauthorized unless valid
      end

      def not_found
        render json: { error: "Empresa o caso inexistente" }, status: :not_found
      end

      def invalid_request(error)
        render json: { error: error.message }, status: :unprocessable_entity
      end
    end
  end
end
