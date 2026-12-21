module Driver
  class StopEvidencesController < BaseController
    def create
      if (params[:client_company_id].present? || params[:client_user_id].present?) &&
          (params[:client_company_id].to_s != current_company.id.to_s || params[:client_user_id].to_s != current_user.id.to_s)
        render json: { code: "session_changed", error: "Cambió la sesión del repartidor. Ingresá nuevamente." }, status: :conflict
        return
      end
      stop = current_company.stops.joins(:delivery_route)
        .where(delivery_routes: { driver_id: current_user.id })
        .find(params[:stop_id])

      evidence_uuid = params[:evidence_uuid].to_s.strip
      operation_id = params[:operation_id].to_s.strip
      kind = params[:kind].to_s.strip
      signed_blob_id = params[:signed_blob_id].to_s.strip

      if evidence_uuid.blank? || operation_id.blank? || signed_blob_id.blank?
        render json: { error: "Faltan datos de evidencia." }, status: :unprocessable_entity
        return
      end

      closure = current_company.sync_operations.find_by(operation_id: operation_id, user_id: current_user.id,
        stop_id: stop.id, action: "close_stop", status: "applied")
      unless closure
        render json: { error: "La entrega todavía no tiene un cierre confirmado para esta evidencia." }, status: :unprocessable_entity
        return
      end

      existing = current_company.stop_evidences.find_by(evidence_uuid: evidence_uuid)
      if existing
        unless existing.stop_id == stop.id
          render json: { error: "La evidencia ya pertenece a otra parada." }, status: :conflict
          return
        end

        render json: { id: existing.id, evidence_uuid: existing.evidence_uuid, idempotent_replay: true }, status: :ok
        return
      end

      file_blob = ActiveStorage::Blob.find_signed(signed_blob_id)
      unless file_blob
        render json: { error: "El archivo subido no es válido.", code: "blob_not_found" }, status: :unprocessable_entity
        return
      end

      unless file_blob.metadata["rutahoy_company_id"].to_s == current_company.id.to_s &&
          file_blob.metadata["rutahoy_uploaded_by_id"].to_s == current_user.id.to_s
        render json: { error: "El archivo no pertenece a esta sesión." }, status: :unprocessable_entity
        return
      end

      unless StopEvidence::KINDS.include?(kind) &&
          StopEvidence::ALLOWED_CONTENT_TYPES.include?(file_blob.content_type) &&
          file_blob.byte_size.between?(1, StopEvidence::MAX_FILE_SIZE)
        file_blob.purge_later if file_blob.attachments.none?
        render json: { error: "El archivo debe ser una foto o PDF de hasta 10 MB." }, status: :unprocessable_entity
        return
      end

      if file_blob.attachments.exists?
        render json: { error: "El archivo ya está asociado a una evidencia." }, status: :unprocessable_entity
        return
      end

      evidence = nil
      ActiveRecord::Base.transaction do
        if kind == "signature"
          existing_sig = stop.stop_evidences.lock.find_by(kind: "signature")
          if existing_sig
            file_blob.purge_later if file_blob.attachments.none?
            render json: { error: "La firma ya fue registrada. Pedí una corrección a administración." }, status: :conflict
            return
          end
        end

        unless evidence
          evidence = current_company.stop_evidences.new(
            stop: stop,
            uploaded_by: current_user,
            operation_id: operation_id,
            evidence_uuid: evidence_uuid,
            kind: kind
          )
          evidence.file.attach(file_blob)
          evidence.save!
        end
      end

      if stop.delivery_route.present?
        DriverSync::BroadcastTrackingUpdate.new(delivery_route: stop.delivery_route, stop: stop).call
      end

      render json: { id: evidence.id, evidence_uuid: evidence.evidence_uuid, idempotent_replay: false }, status: :created
    rescue ActiveRecord::RecordNotFound
      render json: { error: "Parada no encontrada." }, status: :not_found
    rescue ActiveRecord::RecordNotUnique
      existing = current_company.stop_evidences.find_by(evidence_uuid: evidence_uuid)
      render json: { id: existing&.id, evidence_uuid: evidence_uuid, idempotent_replay: true }, status: :ok
    rescue ActiveRecord::RecordInvalid => e
      file_blob&.purge_later if file_blob&.attachments&.none?
      render json: { error: e.record.errors.full_messages.to_sentence }, status: :unprocessable_entity
    end
  end
end
