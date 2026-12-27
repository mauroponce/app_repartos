module DriverSync
  class ReceiptResolution
    InvalidReceipt = Class.new(StandardError)

    def self.target_payment(operation)
      return unless operation.action == "collect_payment"
      target = operation.status == "applied" ? operation : operation.confirmed_operation
      return unless target&.company_id == operation.company_id && target.status == "applied" &&
        target.action == "collect_payment" && target.user_id == operation.user_id
      return if operation.status != "applied" && (!operation.resolved_at? || !%w[retry link].include?(operation.resolution_decision))
      target.company.water_payments.find_by(sync_operation: target, method: "transfer")
    end

    def self.payment_for(operation)
      payment = target_payment(operation)
      return unless payment
      return unless payment.customer_id.to_s == (operation.customer_id || operation.payload["customer_id"]).to_s &&
        payment.delivery_route_id.to_s == (operation.delivery_route_id || operation.payload["delivery_route_id"]).to_s
      payment
    end

    # Orden compartido con administración: operación original, archivo y pago.
    def self.receive!(operation:, blob:, evidence_uuid:)
      if evidence_uuid.present? && !evidence_uuid.to_s.match?(/\A[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\z/i)
        raise InvalidReceipt, "El identificador del comprobante no es válido."
      end
      operation.with_lock do
        blob.lock!
        existing = if evidence_uuid.present?
          SyncOperationEvidence.find_by(company_id: operation.company_id, evidence_uuid: evidence_uuid)
        else
          operation.sync_operation_evidences.joins(:file_attachment).find_by(active_storage_attachments: { blob_id: blob.id })
        end
        if existing
          raise InvalidReceipt, "El comprobante pertenece a otra operación o archivo." unless existing.sync_operation_id == operation.id && existing.file.blob_id == blob.id
          attach_staged!(operation)
          next existing
        end
        payment = payment_for(operation)
        if operation.status == "applied"
          raise InvalidReceipt, "La cobranza no admite este comprobante." unless payment
          payment.with_lock do
            if payment.receipt.attached?
              raise InvalidReceipt, "El pago ya tiene otro comprobante." unless payment.receipt.blob_id == blob.id
            else
              raise InvalidReceipt, "El cobro ya fue confirmado y no admite cambios." unless payment.status == "pending"
              raise InvalidReceipt, "El comprobante ya está asociado a otro registro." if blob.attachments.exists?
              payment.receipt.attach(blob)
            end
          end
          next payment
        end
        raise InvalidReceipt, "La cobranza no admite este comprobante." unless %w[rejected conflict].include?(operation.status)
        raise InvalidReceipt, "El comprobante ya está asociado a otro registro." if blob.attachments.exists?
        evidence = operation.sync_operation_evidences.create!(company_id: operation.company_id,
          evidence_uuid: evidence_uuid.presence || SecureRandom.uuid, kind: "payment_receipt", file: blob)
        attach_staged!(operation)
        evidence
      end
    end

    def self.attach_staged!(operation)
      operation.with_lock do
        payment = payment_for(operation)
        next unless payment
        operation.sync_operation_evidences.where(kind: "payment_receipt", resolved_at: nil).order(:id).each do |evidence|
          attach!(operation: operation, evidence: evidence, payment: payment)
        end
      end
    end

    def self.attach!(operation:, evidence:, payment:, actor: nil, reason: nil)
      raise InvalidReceipt, "Elegí el pago válido de esta cobranza y cliente." unless
        payment == target_payment(operation) && evidence.sync_operation_id == operation.id &&
        payment.customer_id.to_s == (operation.customer_id || operation.payload["customer_id"]).to_s
      raise InvalidReceipt, "Indicá el motivo de la vinculación." if actor && reason.to_s.strip.blank?
      raise InvalidReceipt, "Sólo administración de esta empresa puede vincular." if actor && (!actor.admin? || actor.company_id != operation.company_id)
      blob = evidence.file.blob
      blob.lock!
      payment.with_lock do
        return unless %w[pending confirmed].include?(payment.status)
        if payment.receipt.attached?
          return unless payment.receipt.blob_id == blob.id || actor
        elsif payment.status == "pending"
          payment.receipt.attach(blob)
        else
          # La revisión explícita conserva el archivo como referencia sin modificar el pago confirmado.
          return unless actor
        end
        evidence.update!(resolved_payment: payment, resolved_by: actor, resolved_at: Time.current,
          resolution_reason: actor ? reason.to_s.strip : "Vinculado al pago compatible de la operación conciliada") unless evidence.resolved_at?
      end
    end
  end
end
