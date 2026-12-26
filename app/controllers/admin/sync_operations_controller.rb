module Admin
  class SyncOperationsController < BaseController
    before_action :set_operation

    def show
      @stop = operation_stop
      @confirmed = confirmed_operation(@stop)
      @evidences = @operation.sync_operation_evidences.with_attached_file
      if @operation.action != "close_stop"
        candidates = current_company.sync_operations.where(action: @operation.action, status: "applied")
        candidates = candidates.where(stop_id: @operation.stop_id) if @operation.stop_id
        candidates = candidates.where(customer_id: @operation.customer_id) if @operation.customer_id
        candidates = candidates.where(delivery_route_id: @operation.delivery_route_id) if @operation.delivery_route_id
        @candidates = candidates.order(processed_at: :desc).limit(5).to_a
      end
      if current_company.water_delivery? && [ @confirmed, @operation ].compact.any? { |op| op.payload.key?("product_lines") || op.payload.key?("container_returns") }
        @catalog_comparison = DriverSync::ClosureComparison.call(company: current_company, confirmed: @confirmed, rejected: @operation)
      end
    end

    def resolve
      reason = params[:resolution_reason].to_s.strip
      raise ArgumentError, "Indicá el motivo de la conciliación." if reason.blank?
      decision = params[:resolution_decision].presence || "duplicate"
      ActiveRecord::Base.transaction do
        @operation.lock!
        raise ArgumentError, "La operación ya fue conciliada." if @operation.resolved_at?
        raise ArgumentError, "La operación no requiere conciliación." unless @operation.status.in?(%w[rejected conflict])
        confirmed = case decision
        when "duplicate"
          stop = operation_stop
          match = confirmed_operation(stop)
          unless @operation.action == "close_stop" && stop&.closed? && match
            raise ArgumentError, "No hay un cierre confirmado para conciliar esta operación como duplicado."
          end
          match
        when "link"
          match = current_company.sync_operations.find_by(operation_id: params[:confirmed_operation_id], status: "applied")
          unless match && match.action == @operation.action &&
              (!@operation.stop_id || match.stop_id == @operation.stop_id) &&
              (!@operation.customer_id || match.customer_id == @operation.customer_id) &&
              (!@operation.delivery_route_id || match.delivery_route_id == @operation.delivery_route_id)
            raise ArgumentError, "Elegí una operación confirmada del mismo tipo, cliente, visita y ruta."
          end
          match
        when "link_customer"
          raise ArgumentError, "Esta resolución sólo corresponde a un alta." unless @operation.action == "create_customer"
          customer = current_company.customers.find_by(id: params[:customer_id], active: true)
          raise ArgumentError, "Elegí un cliente activo de la empresa." unless customer
          @operation.customer = customer
          nil
        when "retry"
          raw = params[:corrected_payload].to_s
          raise ArgumentError, "El contenido corregido es demasiado grande." if raw.bytesize > 100_000
          payload = raw.present? ? JSON.parse(raw) : @operation.payload
          raise ArgumentError, "Ingresá un objeto JSON válido." unless payload.is_a?(Hash)
          result = DriverSync::ProcessOperation.new(user: @operation.user, params: {
            operation_id: SecureRandom.uuid, action: @operation.action, payload: payload,
            client_recorded_at: @operation.client_recorded_at&.iso8601
          }).call.operation
          raise ArgumentError, result.error_message || "No se pudo reintentar la operación." unless result.status == "applied"
          result
        when "discard"
          nil
        else
          raise ArgumentError, "Elegí una resolución válida."
        end
        @operation.update!(resolved_by: current_user, resolved_at: Time.current,
          resolution_decision: decision, resolution_reason: reason, confirmed_operation: confirmed)
      end
      notice = decision == "duplicate" ? "Operación conciliada como duplicado." : "Operación conciliada."
      redirect_to admin_sync_operation_path(@operation), notice: notice
    rescue ArgumentError, JSON::ParserError => e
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
