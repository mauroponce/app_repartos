module Driver
  class PaymentReceiptsController < BaseController
    def create
      if (params[:client_company_id].present? || params[:client_user_id].present?) &&
          (params[:client_company_id].to_s != current_company.id.to_s || params[:client_user_id].to_s != current_user.id.to_s)
        return render json: { code: "session_changed", error: "Cambió la sesión del repartidor." }, status: :conflict
      end
      operation = current_company.sync_operations.find_by!(operation_id: params[:operation_id], user: current_user,
        action: "collect_payment")
      blob = ActiveStorage::Blob.find_signed(params[:signed_blob_id].to_s)
      return render json: { error: "El comprobante debe subirse de nuevo.", code: "blob_not_found" }, status: :unprocessable_entity unless blob
      unless blob.service_name == (Rails.env.test? ? "test" : "cloudflare_r2") &&
          blob.metadata["rutahoy_company_id"].to_s == current_company.id.to_s &&
          blob.metadata["rutahoy_uploaded_by_id"].to_s == current_user.id.to_s &&
          WaterPayment::RECEIPT_CONTENT_TYPES.include?(blob.content_type) && blob.byte_size.between?(1, WaterPayment::MAX_RECEIPT_SIZE)
        return render json: { error: "El comprobante no es válido o no pertenece a esta empresa." }, status: :unprocessable_entity
      end
      record = DriverSync::ReceiptResolution.receive!(operation: operation, blob: blob, evidence_uuid: params[:evidence_uuid])
      render json: { id: record.id, operation_id: operation.operation_id }
    rescue DriverSync::ReceiptResolution::InvalidReceipt => e
      render json: { error: e.message }, status: :conflict
    end
  end
end
