module Driver
  class PaymentReceiptsController < BaseController
    def create
      operation = current_company.sync_operations.find_by!(operation_id: params[:operation_id], user: current_user,
        action: "collect_payment", status: "applied")
      payment = current_company.water_payments.where(sync_operation: operation).find_by!(method: "transfer")
      return render json: { id: payment.id, operation_id: operation.operation_id } if payment.receipt.attached?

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
      render json: { id: payment.id, operation_id: operation.operation_id }
    end
  end
end
