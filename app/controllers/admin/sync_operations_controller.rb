module Admin
  class SyncOperationsController < BaseController
    before_action :set_operation, except: :index

    def index
      @date = Date.iso8601(params[:date]) if params[:date].present?
      scope = current_company.sync_operations.where(status: %w[rejected conflict], resolved_at: nil)
      scope = scope.or(current_company.sync_operations.where(id: SyncOperationEvidence.where(company: current_company).pending_receipts.select(:sync_operation_id)))
      scope = scope.where("COALESCE(processed_at, created_at) BETWEEN ? AND ?", @date.beginning_of_day, @date.end_of_day) if @date
      @page = [ params[:page].to_i, 1 ].max
      @operations = scope.includes(:user, :customer, :stop, :delivery_route).order(created_at: :desc)
        .offset((@page - 1) * 100).limit(101).to_a
      @has_more = @operations.size > 100
      @operations = @operations.first(100)
    rescue Date::Error
      redirect_to admin_sync_operations_path, alert: "Elegí una fecha válida."
    end

    def show
      @stop = operation_stop
      @confirmed = confirmed_operation(@stop)
      @evidences = @operation.sync_operation_evidences.with_attached_file
      if @operation.action != "close_stop"
        @candidates = current_company.sync_operations.where(action: @operation.action, status: "applied",
          user: @operation.user, payload: @operation.payload)
          .order(processed_at: :desc).select { |candidate| compatible_link?(candidate) }.first(10)
        @customer_candidates = customer_candidates if @operation.action == "create_customer"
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
          match = current_company.sync_operations.find_by(id: params[:confirmed_operation_id], status: "applied")
          unless match && compatible_link?(match)
            raise ArgumentError, "Elegí una operación confirmada del mismo tipo, cliente, visita y ruta."
          end
          match
        when "link_customer"
          raise ArgumentError, "Esta resolución sólo corresponde a un alta." unless @operation.action == "create_customer"
          customer = customer_candidates.find { |item| item.id.to_s == params[:customer_id].to_s }
          raise ArgumentError, "Elegí un cliente compatible con el alta." unless customer
          @operation.customer = customer
          nil
        when "retry"
          payload = corrected_payload
          if @operation.action == "close_stop" && params[:reviewed_visit_version].present?
            stop = operation_stop
            raise ArgumentError, "La visita no está disponible." unless stop
            stop.lock!
            stop.delivery_route&.lock!
            stop.customer.lock!
            unless stop.status == "pending" && stop.water_visit_version == params[:reviewed_visit_version] && params[:confirm_current_visit] == "1"
              raise ArgumentError, "La visita cambió o falta confirmar su revisión; recargá y compará los datos actuales."
            end
            payload["water_visit_version"] = stop.water_visit_version
          end
          result = DriverSync::ProcessOperation.new(user: @operation.user, params: {
            operation_id: SecureRandom.uuid, action: @operation.action, payload: payload,
            client_recorded_at: @operation.client_recorded_at&.iso8601
          }).call.operation
          raise ArgumentError, result.error_message || "No se pudo reintentar la operación." unless result.status == "applied"
          if @operation.action == "create_customer"
            @operation.customer = result.customer
          end
          result
        when "discard"
          nil
        else
          raise ArgumentError, "Elegí una resolución válida."
        end
        @operation.update!(resolved_by: current_user, resolved_at: Time.current,
          resolution_decision: decision, resolution_reason: reason, confirmed_operation: confirmed)
        DriverSync::ReceiptResolution.attach_staged!(@operation) if @operation.action == "collect_payment" && confirmed
      end
      notice = decision == "duplicate" ? "Operación conciliada como duplicado." : "Operación conciliada."
      redirect_to admin_sync_operation_path(@operation), notice: notice
    rescue ArgumentError, JSON::ParserError => e
      redirect_to admin_sync_operation_path(@operation), alert: e.message
    end

    def resolve_receipt
      @operation.with_lock do
        evidence = @operation.sync_operation_evidences.where(kind: "payment_receipt").find(params[:evidence_id])
        if params[:receipt_decision] == "archive"
          reason = params[:resolution_reason].to_s.strip
          raise ArgumentError, "Indicá el motivo de archivo del comprobante." if reason.blank?
          evidence.update!(resolved_at: Time.current, resolved_by: current_user, resolution_reason: reason) unless evidence.resolved_at?
          next
        end
        payment = DriverSync::ReceiptResolution.target_payment(@operation)
        raise ArgumentError, "No hay un pago compatible; revisá la cobranza antes de vincular." unless payment
        DriverSync::ReceiptResolution.attach!(operation: @operation, evidence: evidence, payment: payment,
          actor: current_user, reason: params[:resolution_reason])
        raise ArgumentError, "El pago ya fue revisado o tiene otro comprobante; el archivo original sigue disponible." unless evidence.reload.resolved_at?
      end
      redirect_to admin_sync_operation_path(@operation), notice: "Comprobante revisado con motivo; archivo original conservado."
    rescue ArgumentError, DriverSync::ReceiptResolution::InvalidReceipt => e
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

    def compatible_link?(candidate)
      return false unless candidate.user_id == @operation.user_id && candidate.action == @operation.action
      return false unless candidate.payload == @operation.payload
      %w[customer_id stop_id delivery_route_id].all? do |key|
        original = [ @operation.public_send(key), @operation.payload[key] ].reject(&:blank?).map(&:to_s).uniq
        target = [ candidate.public_send(key), candidate.payload[key] ].reject(&:blank?).map(&:to_s).uniq
        original.empty? || (original.size == 1 && target == original)
      end
    end

    def customer_candidates
      payload = @operation.payload
      phone = payload["phone"].to_s.gsub(/\D/, "")
      current_company.customers.active.where(locality_id: payload["locality_id"]).where(
        "(lower(name) = lower(:name) AND lower(street) = lower(:street)) OR " \
          "(:phone <> '' AND regexp_replace(COALESCE(phone, ''), '[^0-9]', '', 'g') = :phone)",
        name: payload["name"].to_s, street: payload["street"].to_s, phone: phone.length >= 6 ? phone : ""
      ).order(:name).limit(20).to_a
    end

    def corrected_payload
      allowed = {
        "create_customer" => %w[name street street_number locality_id phone address_details notes duplicate_confirmed],
        "create_order" => %w[scheduled_date notes], "create_sale" => %w[scheduled_date notes delivery_route_id],
        "collect_payment" => %w[reference delivery_route_id], "create_schedule" => %w[weekday interval_weeks starts_on],
        "postpone_stop" => %w[suggested_time reason], "replenish_load" => %w[origin reason delivery_route_id],
        "mark_commercial_opportunity" => %w[status], "start_route" => %w[delivery_route_id], "finish_route" => %w[delivery_route_id],
        "close_stop" => %w[status driver_notes collected_amount]
      }.fetch(@operation.action)
      corrections = params.fetch(:corrections, ActionController::Parameters.new).permit(*allowed, payments: %w[cash transfer],
        products: %w[unit_price quantity], items: %w[quantity]).to_h
      payload = @operation.payload.deep_dup
      corrections.each do |key, value|
        next if value.blank? && key != "suggested_time"
        if key == "delivery_route_id"
          date = payload["scheduled_date"].presence || @operation.delivery_route&.scheduled_date&.iso8601 ||
            current_company.delivery_routes.find_by(id: payload["delivery_route_id"])&.scheduled_date&.iso8601 ||
            @operation.client_recorded_at&.in_time_zone(current_company.time_zone)&.to_date&.iso8601
          route = current_company.delivery_routes.find_by(id: value, driver: @operation.user, scheduled_date: date)
          raise ArgumentError, "Elegí una ruta compatible con el repartidor y la jornada." unless route
          payload[key] = route.id
        elsif key == "payments"
          payload["payments"] = payload.fetch("payments", {}).merge(value.reject { |_, amount| amount.blank? })
        elsif %w[products items].include?(key)
          value.each do |index, changes|
            row = payload.fetch(key, [])[Integer(index)]
            raise ArgumentError, "Artículo inválido." unless row
            row.merge!(changes.reject { |_, field| field.blank? })
          end
        else
          payload[key] = key == "duplicate_confirmed" ? value == "1" : value
        end
      end
      payload
    end
  end
end
