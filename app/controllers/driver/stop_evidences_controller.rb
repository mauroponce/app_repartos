module Driver
  class StopEvidencesController < BaseController
    def create
      stop = current_company.stops.joins(:delivery_route)
        .where(delivery_routes: { driver_id: current_user.id })
        .find(params[:stop_id])

      evidence_uuid = params[:evidence_uuid].to_s.strip
      operation_id = params[:operation_id].to_s.strip
      kind = params[:kind].to_s.strip
      file = params[:file]

      if evidence_uuid.blank? || operation_id.blank? || file.blank?
        render json: { error: "Faltan datos de evidencia." }, status: :unprocessable_entity
        return
      end

      existing = current_company.stop_evidences.find_by(evidence_uuid: evidence_uuid)
      if existing
        render json: { id: existing.id, evidence_uuid: existing.evidence_uuid, idempotent_replay: true }, status: :ok
        return
      end

      evidence = nil
      ActiveRecord::Base.transaction do
        if kind == "signature"
          existing_sig = stop.stop_evidences.lock.find_by(kind: "signature")
          if existing_sig
            existing_sig.assign_attributes(
              uploaded_by: current_user,
              operation_id: operation_id,
              evidence_uuid: evidence_uuid
            )
            existing_sig.file.attach(file)
            existing_sig.save!
            evidence = existing_sig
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
          evidence.file.attach(file)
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
      render json: { error: e.record.errors.full_messages.to_sentence }, status: :unprocessable_entity
    end
  end
end
