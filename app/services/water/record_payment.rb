module Water
  class RecordPayment
    class InvalidPayment < StandardError; end

    def initialize(customer:, amount:, method:, actor:, source:, stop: nil, delivery_route: nil, sync_operation: nil, reference: nil, receipt_blob: nil, office_request_id: nil, received_on: nil)
      @customer, @amount, @method, @actor = customer, amount, method, actor
      @source, @stop, @sync_operation, @reference, @receipt_blob = source, stop, sync_operation, reference, receipt_blob
      @delivery_route = delivery_route || stop&.delivery_route
      @office_request_id = office_request_id.presence
      @received_on = received_on.presence
    end

    def call
      raise InvalidPayment, "La cuenta corriente sólo está disponible para reparto de agua." unless @customer.company.water_delivery?
      raise InvalidPayment, "Medio de pago inválido." unless @customer.company.allowed_payment_methods.include?(@method)
      raise InvalidPayment, "Origen de pago inválido." unless %w[driver office].include?(@source)
      if @office_request_id && @source != "office"
        raise InvalidPayment, "La clave de pedido sólo corresponde a pagos de oficina."
      end
      raise InvalidPayment, "El pago no corresponde a este cliente." if @stop && (@stop.company_id != @customer.company_id || @stop.customer_id != @customer.id)
      raise InvalidPayment, "La operación no corresponde a esta empresa." if @sync_operation && @sync_operation.company_id != @customer.company_id
      raise InvalidPayment, "El actor no corresponde a esta empresa." if @actor.company_id != @customer.company_id
      if @source == "driver" && (!@actor.driver? || @delivery_route&.driver_id != @actor.id ||
          (@stop.nil? && (!@customer.company.driver_independent_collections_enabled? || @sync_operation&.action != "collect_payment")))
        raise InvalidPayment, "El repartidor sólo puede registrar cobros autorizados de su ruta."
      end
      if @source == "office" && !@actor.admin?
        raise InvalidPayment, "Sólo administración puede registrar anticipos o pagos fuera de ruta."
      end
      if @sync_operation && (@sync_operation.user_id != @actor.id || @sync_operation.stop_id.present? && @sync_operation.stop_id != @stop&.id)
        raise InvalidPayment, "La operación no corresponde al actor o a la visita."
      end

      amount = BigDecimal(@amount.to_s)
      raise InvalidPayment, "Ingresá un importe positivo con hasta dos decimales." unless amount.positive? && amount.round(2) == amount
      received_at = if @sync_operation && @source == "driver"
        @sync_operation.client_recorded_at || @sync_operation.processed_at || Time.current
      elsif @received_on && @source == "office"
        date = Date.iso8601(@received_on.to_s)
        raise InvalidPayment, "La fecha del pago no puede ser futura." if date > Date.current
        date.in_time_zone.change(hour: 12)
      else
        Time.current
      end

      @customer.with_lock do
        if @office_request_id && (existing = WaterPayment.find_by(office_request_id: @office_request_id))
          if existing.customer_id != @customer.id || existing.company_id != @customer.company_id ||
              existing.actor_id != @actor.id || existing.amount != amount || existing.method != @method ||
              existing.stop_id != @stop&.id || existing.reference != @reference ||
              (@received_on && existing.received_at.to_date != received_at.to_date)
            raise InvalidPayment, "La clave de pago ya fue utilizada con otros datos."
          end
          return existing
        end
        if @receipt_blob
          validate_receipt_blob!
          if @receipt_blob.attachments.exists?
            raise InvalidPayment, "Este comprobante ya está asociado a un pago."
          end
        end
        payment = @customer.water_payments.build(
          company: @customer.company, stop: @stop, delivery_route: @delivery_route, sync_operation: @sync_operation,
          actor: @actor, amount: amount, method: @method,
          status: @method == "cash" ? "confirmed" : "pending",
          source: @source, reference: @reference, received_at: received_at,
          office_request_id: @office_request_id
        )
        payment.receipt.attach(@receipt_blob) if @receipt_blob
        payment.save!
        if payment.status == "confirmed"
          payment.create_account_entry!(
            company: @customer.company, customer: @customer, stop: @stop,
            actor: @actor, amount: -amount, kind: "payment"
          )
        end
        payment
      end
    rescue ArgumentError
      raise InvalidPayment, "Ingresá un importe válido."
    end

    private

    def validate_receipt_blob!
      metadata = @receipt_blob.metadata
      valid = @receipt_blob.service_name == (Rails.env.test? ? "test" : "cloudflare_r2") &&
        metadata["rutahoy_company_id"].to_s == @customer.company_id.to_s &&
        metadata["rutahoy_uploaded_by_id"].to_s == @actor.id.to_s &&
        WaterPayment::RECEIPT_CONTENT_TYPES.include?(@receipt_blob.content_type) &&
        @receipt_blob.byte_size.between?(1, WaterPayment::MAX_RECEIPT_SIZE)
      raise InvalidPayment, "El comprobante no es válido o no pertenece a esta empresa." unless valid
    end
  end
end
