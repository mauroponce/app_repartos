module Driver
  class PaymentReceiptsController < BaseController
    def create
      operation = current_company.sync_operations.find_by!(operation_id: params[:operation_id], user: current_user,
        action: "collect_payment")
      payment = DriverSync::ReceiptResolution.payment_for(operation)
      return render json: { id: payment.id, operation_id: operation.operation_id } if payment&.receipt&.attached?

      blob = ActiveStorage::Blob.find_signed(params[:signed_blob_id].to_s)
      return render json: { error: "El comprobante debe subirse de nuevo.", code: "blob_not_found" },
        status: :unprocessable_entity unless blob
      unless blob && blob.service_name == (Rails.env.test? ? "test" : "cloudflare_r2") &&
          blob.metadata["rutahoy_company_id"].to_s == current_company.id.to_s &&
          blob.metadata["rutahoy_uploaded_by_id"].to_s == current_user.id.to_s &&
          WaterPayment::RECEIPT_CONTENT_TYPES.include?(blob.content_type) &&
          blob.byte_size.between?(1, WaterPayment::MAX_RECEIPT_SIZE)
        return render json: { error: "El comprobante no es válido o no pertenece a esta empresa." }, status: :unprocessable_entity
      end

      if payment
        payment.with_lock do
          if payment.receipt.attached?
            return render json: { id: payment.id, operation_id: operation.operation_id }
          elsif payment.status == "confirmed"
            return render json: { error: "El cobro ya fue confirmado y no admite cambios." }, status: :conflict
          elsif blob.attachments.exists?
            return render json: { error: "El comprobante ya está asociado a otro pago." }, status: :conflict
          else
            payment.receipt.attach(blob)
          end
        end
        return render json: { id: payment.id, operation_id: operation.operation_id }
      end
      unless %w[rejected conflict].include?(operation.status) && !operation.resolved_at?
        return render json: { error: "La cobranza no admite este comprobante." }, status: :conflict
      end
      evidence_uuid = params[:evidence_uuid].to_s
      return render json: { error: "Falta identificar el comprobante." }, status: :unprocessable_entity if evidence_uuid.blank?
      existing = SyncOperationEvidence.find_by(company: current_company, evidence_uuid: evidence_uuid)
      if existing
        return render json: { error: "El comprobante pertenece a otra operación." }, status: :conflict if existing.sync_operation_id != operation.id
        return render json: { id: existing.id, operation_id: operation.operation_id }
      end
      if blob.attachments.exists?
        return render json: { error: "El comprobante ya está asociado a otro pago." }, status: :conflict
      end
      evidence = operation.sync_operation_evidences.create!(company: current_company, evidence_uuid: evidence_uuid,
        kind: "payment_receipt", file: blob)
      render json: { id: evidence.id, operation_id: operation.operation_id }
    end
  end
end
