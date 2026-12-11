class DriverOperationSync
  class Unauthorized < StandardError; end
  class ReusedIdentifier < StandardError; end

  def self.call(user:, attributes:)
    id = attributes.fetch(:operation_id).to_s.downcase
    raise ArgumentError, "UUID de operación inválido" unless id.match?(/\A[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\z/i)
    payload = attributes.slice(:visit_id, :run_id, :status, :notes, :items, :recorded_at, :proof, :receipt_version, :failure_reason, :receiver_name, :location, :evidence, :operation_type, :checkpoint, :occurred_at).deep_stringify_keys
    digest = Digest::SHA256.hexdigest(payload.to_json)
    user.company.with_lock do
      # Recheck under the same lock used for reassignment and execution.
      raise Unauthorized unless user.reload.active? && user.driver?
      records = user.company.driver_sync_operations.where(user_id: user.id)
      if (existing = records.find_by(operation_id: id))
        raise ReusedIdentifier, "El UUID ya corresponde a otro contenido; conservá ambos registros para revisión" unless existing.payload_digest == digest
        return existing
      end
      return record_run_event(records: records, user: user, id: id, payload: payload, digest: digest) if payload["operation_type"] == "run_event"
      proof = DriverWorkSnapshot.read(payload["proof"])
      raise Unauthorized unless proof && proof["company_id"] == user.company_id && proof["user_id"] == user.id
      raise Unauthorized unless proof["visit_id"].to_s == payload["visit_id"].to_s
      evidences = DeliveryEvidence.resolve_manifest!(user: user, operation_id: id, visit_id: payload["visit_id"], manifest: payload["evidence"])
      operation = records.new(user: user, operation_id: id, visit_id: payload["visit_id"],
        payload: payload.merge("download_snapshot" => proof["snapshot"]), payload_digest: digest, status: :conflict)
      operation.recorded_at = Time.iso8601(payload["recorded_at"].to_s) rescue nil
      # A savepoint rolls back every item if validation of a later item fails.
      begin
        ApplicationRecord.transaction(requires_new: true) do
          visit = AuditContext.set(user: user, source: "offline", operation_id: id) do
            if payload["operation_type"] == "visit_checkpoint"
              raise ArgumentError, "Un horario no admite evidencias" if evidences.any?
              DriverVisitCheckpointRecorder.call(user: user, visit_id: payload["visit_id"], checkpoint: payload["checkpoint"], occurred_at: payload["occurred_at"], offline_proof: proof)
            elsif payload["operation_type"].blank? || payload["operation_type"] == "visit_confirmation"
              DriverVisitRecorder.call(user: user, visit_id: payload["visit_id"], attributes: payload.deep_symbolize_keys, offline_proof: proof)
            else
              raise ArgumentError, "Tipo de operación inválido"
            end
          end
          operation.status = :synced
          operation.result = { visit_id: visit.id, visit_status: visit.status, confirmed_at: visit.confirmed_at,
            evidence_ids: evidences.map(&:evidence_uuid),
            checkpoint: payload["operation_type"] == "visit_checkpoint" ? payload["checkpoint"] : nil,
            occurred_at: payload["operation_type"] == "visit_checkpoint" ? visit.attributes[payload["checkpoint"]] : nil,
            orders: visit.delivery_orders.map { |order| { id: order.id, status: order.status, fulfillment: order.fulfillment_result } } }
        end
      rescue ActiveRecord::RecordNotFound
        operation.result = { code: "visit_unavailable", message: "La visita ya no está disponible para este repartidor. Administración debe revisar el intento." }
      rescue DriverVisitRecorder::Conflict => error
        operation.result = { code: "business_conflict", message: error.message }
      rescue ArgumentError, KeyError, ActiveRecord::RecordInvalid => error
        operation.status = :invalid
        operation.result = { code: "validation_error", message: error.message }
      end
      operation.save!
      evidences.each { |evidence| evidence.update!(driver_sync_operation: operation) }
      operation
    end
  end

  def self.record_run_event(records:, user:, id:, payload:, digest:)
    proof = DriverWorkSnapshot.read_run(payload["proof"])
    raise Unauthorized unless proof && proof["company_id"] == user.company_id && proof["user_id"] == user.id && proof["run_id"].to_s == payload["run_id"].to_s
    run = user.company.delivery_runs.lock.find_by(id: payload["run_id"])
    raise Unauthorized unless run
    event = payload["checkpoint"]
    raise ArgumentError, "Evento de recorrido inválido" unless event.in?(%w[start finish])
    declared = Time.iso8601(payload["occurred_at"].to_s)
    raise ArgumentError, "Hora declarada fuera de rango" unless declared.between?(run.scheduled_date.in_time_zone(user.company.time_zone).beginning_of_day - 2.hours, Time.current + 5.minutes)
    operation = records.new(user: user, delivery_run: run, operation_id: id, payload: payload, payload_digest: digest, status: :conflict, recorded_at: declared)
    if proof["expires_at"].to_i <= Time.current.to_i || run.driver_id != user.id || run.assignment_version != proof["assignment_version"] || run.scheduled_date.iso8601 != proof["scheduled_date"] || !run.status.in?(%w[assigned in_progress completed]) || run.routing_blocked?
      operation.result = { code: "assignment_changed", message: "La hoja cambió o fue reasignada. Administración debe revisar este evento offline." }
    elsif event == "start" && run.declared_started_at.nil?
      run.update!(declared_started_at: declared, start_received_at: Time.current, status: run.completed? ? :completed : :in_progress)
      operation.status = :synced
    elsif event == "finish" && run.declared_started_at && run.declared_finished_at.nil? && declared >= run.declared_started_at
      run.update!(declared_finished_at: declared, finish_received_at: Time.current)
      operation.status = :synced
    else
      operation.result = { code: "run_event_conflict", message: "El evento no coincide con el estado actual de la hoja. Administración debe revisarlo." }
    end
    operation.result = { run_id: run.id, checkpoint: event, occurred_at: payload["occurred_at"], received_at: Time.current.iso8601,
      pending_visits: run.visits.pending.count } if operation.status_synced?
    operation.save!
    operation
  end
end
