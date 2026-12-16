module Driver
  class SyncOperationsController < BaseController
    def create
      result = DriverSync::ProcessOperation.new(
        user: current_user,
        params: params.permit(:operation_id, :action_type, :client_recorded_at, payload: {})
                      .to_h
                      .then { |h| h.merge("action" => h.delete("action_type") || params[:operation_action]) }
      ).call

      render json: {
        operation_id: result.operation.operation_id,
        status: result.operation.status,
        idempotent_replay: result.idempotent_replay,
        error_message: result.operation.error_message
      }, status: result.operation.status == "applied" ? :ok : :unprocessable_entity
    rescue ArgumentError => e
      render json: { error: e.message }, status: :bad_request
    end
  end
end
