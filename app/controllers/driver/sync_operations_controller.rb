module Driver
  class SyncOperationsController < BaseController
    def resolutions
      ids = Array(params[:operation_ids]).first(100)
      scope = current_company.sync_operations.where(user: current_user).where.not(resolved_at: nil)
      scope = scope.where(operation_id: ids) if ids.any?
      resolved = scope.includes(:delivery_route, stop: :customer).map do |operation|
        { operation_id: operation.operation_id, action: operation.action,
          date: operation.delivery_route&.scheduled_date&.iso8601,
          customer_name: operation.stop&.customer&.display_name,
          error_message: operation.error_message, resolution_reason: operation.resolution_reason,
          resolution_decision: operation.resolution_decision,
          customer_id: operation.customer_id || operation.confirmed_operation&.customer_id,
          resolved_at: operation.resolved_at.iso8601 }
      end
      render json: { resolved: resolved.map { |item| item[:operation_id] }, details: resolved }
    end

    def create
      if client_identity_mismatch?
        render json: { code: "session_changed", error: "Cambió la sesión del repartidor. Ingresá nuevamente." }, status: :conflict
        return
      end
      result = DriverSync::ProcessOperation.new(
        user: current_user,
        params: params.permit(:operation_id, :action_type, :client_recorded_at, payload: {})
                      .to_h
                      .then { |h| h.merge("action" => h.delete("action_type") || params[:operation_action]) }
      ).call

      render json: {
        operation_id: result.operation.operation_id,
        status: result.operation.status,
        customer_id: result.operation.customer_id,
        duplicate_candidate_ids: result.operation.payload["duplicate_candidate_ids"],
        scheduled_date: (result.operation.delivery_route&.scheduled_date || result.operation.stop&.scheduled_date)&.iso8601,
        idempotent_replay: result.idempotent_replay,
        load_warnings: result.operation.load_warnings,
        error_message: result.operation.error_message
      }, status: result.operation.status == "applied" ? :ok : :unprocessable_entity
    rescue ArgumentError => e
      render json: { error: e.message }, status: :bad_request
    end

    private

    def client_identity_mismatch?
      return false if params[:client_company_id].blank? && params[:client_user_id].blank?

      params[:client_company_id].to_s != current_company.id.to_s || params[:client_user_id].to_s != current_user.id.to_s
    end
  end
end
