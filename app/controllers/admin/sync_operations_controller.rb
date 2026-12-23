module Admin
  class SyncOperationsController < BaseController
    before_action :set_operation

    def show
      @stop = operation_stop
      @confirmed = confirmed_operation(@stop)
      @evidences = @operation.sync_operation_evidences.with_attached_file
      if current_company.water_delivery? && [ @confirmed, @operation ].compact.any? { |op| op.payload.key?("product_lines") || op.payload.key?("container_returns") }
        @catalog_comparison = DriverSync::ClosureComparison.call(company: current_company, confirmed: @confirmed, rejected: @operation)
      end
    end

    def resolve
      reason = params[:resolution_reason].to_s.strip
      raise ArgumentError, "Indicá el motivo de la conciliación." if reason.blank?

      @operation.with_lock do
        raise ArgumentError, "La operación ya fue conciliada." if @operation.resolved_at?
        stop = operation_stop
        confirmed = confirmed_operation(stop)
        unless @operation.action == "close_stop" && %w[rejected conflict].include?(@operation.status) && stop&.closed? && confirmed
          raise ArgumentError, "No hay un cierre confirmado para conciliar esta operación como duplicado."
        end
        @operation.update!(resolved_by: current_user, resolved_at: Time.current,
          resolution_decision: "duplicate", resolution_reason: reason, confirmed_operation: confirmed)
      end
      redirect_to admin_sync_operation_path(@operation), notice: "Operación conciliada como duplicado."
    rescue ArgumentError => e
      redirect_to admin_sync_operation_path(@operation), alert: e.message
    end

    private

    def set_operation
      @operation = current_company.sync_operations.find(params[:id])
    end

    def operation_stop
      id = @operation.stop_id || @operation.payload["stop_id"]
      current_company.stops.find_by(id: id)
    end

    def confirmed_operation(stop)
      return unless stop
      current_company.sync_operations.find_by(stop_id: stop.id, action: "close_stop", status: "applied")
    end
  end
end
