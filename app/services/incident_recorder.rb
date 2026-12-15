class IncidentRecorder
  def self.report_manual_v4(user:, operation_id:, attributes:, photos: [])
    raise WorkflowCommands::Forbidden unless user.manages_customers?
    values = attributes.deep_symbolize_keys
    raise ArgumentError, "Podés adjuntar hasta 4 fotos" if photos.length > 4
    prepared_photos = photos.map { |photo| IncidentPhotoUpload.prepare(photo) }
    WorkflowCommands.call(user: user, operation_id: operation_id,
      payload: { type: "incident_manual_v4", attributes: values, photos: prepared_photos.map { |photo| photo[:sha256] } }) do
      company = user.company
      run = company.delivery_runs.published_to_driver.where(status: %w[assigned in_progress]).find(values[:delivery_run_id])
      raise ArgumentError, "La hoja todavía no está publicada" unless run.published_for_follow_up?
      visit = run.visits.find(values[:visit_id]) if values[:visit_id].present?
      cause = company.incident_causes.active.find(values[:cause_id])
      outcome = values[:outcome].presence || (visit ? "pending_notice" : "route_problem")
      raise ArgumentError, "Elegí un resultado válido" unless outcome.in?(%w[pending_notice failed partial route_problem])
      raise ArgumentError, "Elegí una parada para este resultado" if outcome != "route_problem" && !visit
      raise ArgumentError, "El problema en ruta no lleva una parada" if outcome == "route_problem" && visit
      raise ArgumentError, "Una entrega parcial requiere una causa de mercadería" if outcome == "partial" && cause.group != "goods"
      raise ArgumentError, "Elegí una causa de ruta" if visit.nil? && cause.group != "route"
      raise ArgumentError, "Elegí una causa de visita o mercadería" if visit && cause.group == "route"
      description = values[:description].to_s.strip
      raise ArgumentError, "Completá el comentario" if cause.comment_required? && description.blank?
      raise ArgumentError, "El comentario admite hasta 4.000 caracteres" if description.length > 4000
      priority = values[:urgent] == "true" || values[:urgent] == true || cause.priority == "urgent" ? "urgent" : "normal"
      incident = if outcome.in?(%w[partial failed])
        raise ArgumentError, "La parada ya tiene un resultado" unless visit.pending?
        rows = Array(values[:items])
        validate_partial!(visit, rows) if outcome == "partial"
        packages = outcome == "partial" ? pending_packages(visit, rows, values[:pending_packages]) : nil
        if outcome == "partial" && company.vehicles_enabled? && company.capacity_control_enabled? && packages.nil?
          raise ArgumentError, "Indicá los paquetes pendientes para controlar la capacidad del reintento"
        end
        failure_reason = { "closed" => "closed", "rejected" => "rejected", "absent" => "absent",
          "shortage" => "shortage", "damaged" => "damaged" }.fetch(Incident.kind_for_cause(cause), "other")
        metadata = { incident_cause: cause, cause_name: cause.name, priority: priority,
          outcome: outcome, pending_packages: packages }
        Current.set(incident_report_metadata: metadata) do
          visit.status = outcome == "partial" ? "completed" : { "closed" => "closed", "rejected" => "rejected" }.fetch(Incident.kind_for_cause(cause), "not_attended")
          visit.confirmed_by = user
          visit.receipt_version = 1
          visit.recorded_at = Time.current
          visit.recorded_at_source = "server"
          visit.failure_reason = failure_reason
          visit.notes = description.presence || cause.name
          rows.each { |row| visit.delivery_items.find { |item| item.id.to_s == row[:id].to_s }.delivered_quantity = row[:delivered_quantity] } if outcome == "partial"
          visit.save!
        end
        run.update!(status: run.visits.pending.exists? ? :in_progress : :completed) if run.assigned? || run.in_progress?
        company.incidents.find_by!(source_key: "visit:#{visit.id}:execution")
      else
        company.incidents.create!(reporter: user, driver: run.driver, delivery_run: run, visit: visit,
          customer: visit&.customer, source_key: "manual:#{operation_id}", source: "manual",
          incident_cause: cause, cause_name: cause.name, kind: Incident.kind_for_cause(cause),
          outcome: outcome, priority: priority,
          vehicle_blocked: !visit && values[:vehicle_blocked].in?([ "true", true ]),
          description: description.presence || cause.name, occurred_at: Time.current,
          context: visit ? snapshot(visit) : { run_name: run.name, vehicle_id: run.vehicle_id })
      end
      company.workflow_events.create!(incident: incident, user: user, action: "reported",
        message: "Administración registró el aviso manualmente: #{incident.description}")
      photo_ids = prepared_photos.map do |photo|
        record = company.incident_photos.new(incident: incident, user: user, file_uuid: SecureRandom.uuid, sha256: photo[:sha256])
        record.file.attach(io: StringIO.new(photo[:bytes]), filename: "incidencia-#{incident.id}.jpg", content_type: "image/jpeg",
          identify: false, metadata: { analyzed: true, width: photo[:width], height: photo[:height] })
        record.save!
        record.id
      end
      { incident_id: incident.id, attachment_ids: photo_ids }
    end
  end

  def self.report_v4(user:, operation_id:, attributes:, photos: [])
    raise WorkflowCommands::Forbidden unless user.driver?
    values = attributes.deep_symbolize_keys
    WorkflowCommands.call(user: user, operation_id: operation_id, payload: { type: "incident_report_v4", attributes: values.except(:photos) }) do
      cause_data = IncidentCause.read_offline_token(values[:cause_token])
      raise ArgumentError, "Actualizá las causas antes de reportar" unless cause_data && cause_data["company_id"] == user.company_id && cause_data["id"].to_s == values[:cause_id].to_s
      cause = user.company.incident_causes.find(values[:cause_id])
      raise ArgumentError, "La causa cambió de grupo; actualizá la pantalla" unless cause.group == cause_data["group"]
      outcome = values[:outcome].to_s
      raise ArgumentError, "Elegí un resultado válido" unless outcome.in?(%w[partial failed pending_notice route_problem])
      raise ArgumentError, "Elegí una causa de mercadería" if outcome == "partial" && cause.group != "goods"
      raise ArgumentError, "Elegí una causa de ruta" if outcome == "route_problem" && cause.group != "route"
      raise ArgumentError, "Elegí una causa de visita o mercadería" if outcome.in?(%w[failed pending_notice]) && cause.group == "route"
      description = values[:description].to_s.strip
      raise ArgumentError, "Completá el comentario" if cause_data["comment_required"] && description.blank?
      raise ArgumentError, "El comentario admite hasta 4.000 caracteres" if description.length > 4000
      at = Time.iso8601(values[:occurred_at].to_s)
      raise ArgumentError, "El horario informado no es válido" if at > 5.minutes.from_now || at < 7.days.ago
      run = user.company.delivery_runs.published_to_driver.where(driver_id: user.id, status: %w[assigned in_progress]).find(values[:delivery_run_id])
      raise ArgumentError, "La hoja ya no está publicada" unless run.published_for_follow_up?
      visit = run.visits.find(values[:visit_id]) if values[:visit_id].present?
      raise ArgumentError, "Elegí una parada de esta hoja" if outcome != "route_problem" && !visit
      raise ArgumentError, "El problema en ruta no lleva una parada" if outcome == "route_problem" && visit
      raise DriverVisitRecorder::Conflict, "La parada ya tiene un resultado" if visit && !visit.pending?
      if outcome == "pending_notice"
        proof = DriverWorkSnapshot.read(values[:proof])
        raise WorkflowCommands::Forbidden, "La parada cambió desde la descarga" unless proof && proof["company_id"] == user.company_id && proof["user_id"] == user.id &&
          proof["visit_id"].to_s == visit.id.to_s && proof["expires_at"].to_i >= Time.current.to_i && DriverWorkSnapshot.matches?(visit, proof)
      end
      if outcome == "route_problem"
        proof = DriverWorkSnapshot.read_run(values[:run_proof])
        raise WorkflowCommands::Forbidden, "La hoja cambió desde la descarga" unless proof && proof["company_id"] == user.company_id && proof["user_id"] == user.id &&
          proof["run_id"].to_s == run.id.to_s && proof["assignment_version"] == run.assignment_version && proof["expires_at"].to_i >= Time.current.to_i
      end
      location = location_attributes(values[:location])
      parent = user.company.incidents.find_by(retry_delivery_run_id: run.id)
      metadata = { incident_cause: cause, cause_name: cause_data["name"], priority: (values[:urgent] == true || values[:urgent] == "true" || cause_data["priority"] == "urgent") ? "urgent" : "normal",
        outcome: outcome, parent_incident: parent, pending_packages: nil, location: location }
      incident = if outcome.in?(%w[partial failed])
        proof = DriverWorkSnapshot.read(values[:proof])
        raise WorkflowCommands::Forbidden, "La parada cambió desde la descarga" unless proof && proof["company_id"] == user.company_id && proof["user_id"] == user.id && proof["visit_id"].to_s == visit.id.to_s
        status = outcome == "partial" ? "completed" : { "closed" => "closed", "rejected" => "rejected" }.fetch(Incident.kind_for_cause(cause), "not_attended")
        items = Array(values[:items])
        if outcome == "partial"
          validate_partial!(visit, items)
          metadata[:pending_packages] = pending_packages(visit, items, values[:pending_packages])
          if user.company.vehicles_enabled? && user.company.capacity_control_enabled? && metadata[:pending_packages].nil?
            raise ArgumentError, "Indicá los paquetes pendientes para controlar la capacidad del reintento"
          end
        end
        reason = Incident.kind_for_cause(cause)
        failure_reason = { "closed" => "closed", "rejected" => "rejected", "absent" => "absent", "shortage" => "shortage", "damaged" => "damaged" }.fetch(reason, "other")
        Current.set(incident_report_metadata: metadata) do
          DriverVisitRecorder.call(user: user, visit_id: visit.id, offline_proof: proof,
            attributes: { status: status, items: items, notes: description.presence || cause_data["name"],
              receipt_version: 1, failure_reason: failure_reason, recorded_at: at.iso8601, location: values[:location] })
        end
        user.company.incidents.find_by!(source_key: "visit:#{visit.id}:execution")
      else
        user.company.incidents.create!(reporter: user, driver: user, delivery_run: run, visit: visit, customer: visit&.customer,
          source_key: "manual:#{operation_id}", source: "manual", kind: Incident.kind_for_cause(cause),
          incident_cause: cause, cause_name: cause_data["name"], outcome: outcome, priority: metadata[:priority],
          vehicle_blocked: outcome == "route_problem" && (values[:vehicle_blocked] == true || values[:vehicle_blocked] == "true"),
          description: description.presence || cause_data["name"], occurred_at: at, parent_incident: parent,
          context: { run_name: run.name, vehicle_id: run.vehicle_id }, **location)
      end
      photos.each do |photo|
        record = user.company.incident_photos.new(incident: incident, user: user, file_uuid: photo.fetch(:id), sha256: photo.fetch(:sha256))
        record.file.attach(photo.fetch(:blob))
        record.save!
      end
      user.company.workflow_events.create!(incident: incident, user: user, action: "reported",
        message: outcome.in?(%w[partial failed]) ? "Reportó #{incident.display_cause}. El resultado se registró en la misma operación." : incident.description)
      if parent && outcome.in?(%w[partial failed]) && !parent.terminal?
        parent.update!(status: "resolved", resolved_at: Time.current, resolution: "El reintento generó la incidencia ##{incident.id}; el saldo continúa allí.")
        user.company.workflow_events.create!(incident: parent, user: user, action: "retry_follow_up", message: parent.resolution)
      end
      { incident_id: incident.id, visit_id: visit&.id, visit_status: visit&.reload&.status,
        pending_packages: incident.pending_packages, attachment_ids: photos.map { |photo| photo.fetch(:id) } }
    end
  end

  def self.validate_partial!(visit, rows)
    items = visit.delivery_items.order(:id).to_a
    ids = rows.map { |row| row[:id].to_s }
    raise ArgumentError, "Indicá la cantidad entregada de cada producto" unless ids.uniq.size == ids.size && ids.sort == items.map { |item| item.id.to_s }.sort
    delivered = items.sum do |item|
      raw = rows.find { |row| row[:id].to_s == item.id.to_s }[:delivered_quantity]
      quantity = BigDecimal(raw.to_s)
      raise ArgumentError, "La cantidad entregada está fuera del pedido" if quantity.negative? || quantity > item.planned_quantity
      quantity
    end
    total = items.sum(&:planned_quantity)
    raise ArgumentError, "Para una entrega parcial indicá cuánto entregaste y cuánto faltó" unless delivered.positive? && delivered < total
  rescue ArgumentError => error
    raise ArgumentError, error.message.presence || "Revisá las cantidades"
  end

  def self.pending_packages(visit, rows, explicit)
    if explicit.present?
      count = Integer(explicit.to_s, 10)
      raise ArgumentError, "Indicá entre 1 y 999999 paquetes pendientes" unless count.between?(1, 999_999)
      return count
    end
    orders = visit.delivery_orders.includes(delivery_order_items: :delivery_item).to_a
    return nil if orders.empty? || orders.any? { |order| order.package_count.nil? }
    items = visit.delivery_items.to_a
    return nil unless items.all? { |item| item.unit.in?(%w[box bag pack]) && item.planned_quantity.frac.zero? }
    planned = items.sum(&:planned_quantity)
    return nil unless orders.sum(&:package_count) == planned
    delivered = rows.sum { |row| BigDecimal(row[:delivered_quantity].to_s) }
    (planned - delivered).to_i
  rescue ArgumentError
    raise ArgumentError, "Indicá una cantidad válida de paquetes pendientes"
  end

  def self.location_attributes(values)
    return {} if values.blank?
    latitude = BigDecimal(values.fetch(:latitude).to_s)
    longitude = BigDecimal(values.fetch(:longitude).to_s)
    accuracy = BigDecimal(values.fetch(:accuracy).to_s)
    captured = Time.iso8601(values.fetch(:captured_at).to_s)
    raise ArgumentError, "Ubicación fuera de rango" unless latitude.between?(-90, 90) && longitude.between?(-180, 180) && accuracy.between?(0, 100_000_000) && captured <= 5.minutes.from_now
    { location_latitude: latitude, location_longitude: longitude, location_accuracy: accuracy,
      location_captured_at: captured, location_source: "driver_explicit" }
  end

  def self.report(user:, operation_id:, attributes:, photos: [])
    raise WorkflowCommands::Forbidden unless user.driver?
    values = attributes.symbolize_keys
    WorkflowCommands.call(user: user, operation_id: operation_id, payload: { type: "incident_report", attributes: values }) do
      raise WorkflowCommands::Forbidden unless user.driver?
      visit = user.company.visits.joins(:delivery_run).where(delivery_runs: { driver_id: user.id }).find(values[:visit_id]) if values[:visit_id].present?
      run = visit&.delivery_run
      run ||= user.company.delivery_runs.where(driver_id: user.id).find(values[:delivery_run_id]) if values[:delivery_run_id].present?
      if values[:visit_id].present? && values[:delivery_run_id].present? && visit.delivery_run_id.to_s != values[:delivery_run_id].to_s
        raise ArgumentError, "La visita no corresponde a la ruta"
      end
      at = Time.iso8601(values[:occurred_at].to_s)
      raise ArgumentError, "El horario informado no es válido" if at > 5.minutes.from_now || at < 7.days.ago
      incident = user.company.incidents.create!(reporter: user, driver: user, visit: visit, delivery_run: run, customer: visit&.customer,
        source_key: "manual:#{operation_id}", kind: values[:kind], priority: values[:priority].presence || "normal", description: values[:description], occurred_at: at,
        context: visit ? snapshot(visit) : { run_name: run&.name })
      photos.each do |photo|
        record = user.company.incident_photos.new(incident: incident, user: user, file_uuid: photo.fetch(:id), sha256: photo.fetch(:sha256))
        record.file.attach(photo.fetch(:blob))
        record.save!
      end
      user.company.workflow_events.create!(incident: incident, user: user, action: "reported", message: incident.description)
      { incident_id: incident.id, attachment_ids: photos.map { |photo| photo.fetch(:id) } }
    end
  end

  def self.from_visit(visit)
    return if visit.pending?
    close_pending_notice(visit)
    items = visit.delivery_items.to_a
    partial = visit.completed? && items.any? { |item| item.delivered_quantity && item.delivered_quantity < item.planned_quantity }
    return if visit.completed? && !partial
    visit.company.with_lock do
      key = "visit:#{visit.id}:execution"
      return visit.company.incidents.find_by(source_key: key) if visit.company.incidents.exists?(source_key: key)
      kind = { "not_attended" => "absent", "closed" => "closed", "rejected" => "rejected", "rescheduled" => "other" }[visit.status] || "shortage"
      reason = { "absent" => "absent", "closed" => "closed", "rejected" => "rejected", "shortage" => "shortage", "damaged" => "damaged", "customer_request" => "other", "other" => "other" }[visit.failure_reason]
      existing = visit.company.incidents.unresolved.find_by(visit_id: visit.id, kind: reason || kind)
      if existing
        unless existing.workflow_events.exists?(action: "execution_recorded")
          visit.company.workflow_events.create!(incident: existing, user: visit.confirmed_by, action: "execution_recorded", message: "Resultado original de la visita registrado", changeset: snapshot(visit))
        end
        return existing
      end
      metadata = Current.incident_report_metadata if Current.incident_report_metadata && Current.incident_report_metadata[:incident_cause]
      incident = visit.company.incidents.create!(source_key: key, source: "automatic", reporter: visit.confirmed_by,
        driver: visit.confirmed_by&.driver? ? visit.confirmed_by : visit.delivery_run.driver, delivery_run: visit.delivery_run, visit: visit, customer: visit.customer,
        kind: reason || kind, description: visit.notes.presence || (partial ? "Entrega con cantidades inferiores a las planificadas" : "Visita finalizada sin entrega"),
        occurred_at: visit.confirmed_at || visit.completed_at, context: snapshot(visit),
        incident_cause: metadata&.dig(:incident_cause), cause_name: metadata&.dig(:cause_name), outcome: metadata&.dig(:outcome),
        pending_packages: metadata&.dig(:pending_packages), parent_incident: metadata&.dig(:parent_incident),
        priority: metadata&.dig(:priority) || "normal", **(metadata&.dig(:location) || {}))
      visit.company.workflow_events.create!(incident: incident, user: visit.confirmed_by, action: "detected", message: "Incidencia detectada desde la ejecución. No modifica el registro original.")
      incident
    end
  end

  def self.close_pending_notice(visit)
    visit.company.incidents.where(visit_id: visit.id, outcome: "pending_notice", status: %w[open needs_decision follow_up]).find_each do |incident|
      incident.update!(status: "resolved", resolved_at: Time.current, resolution: "La parada recibió un resultado confirmado.")
      visit.company.workflow_events.create!(incident: incident, user: visit.confirmed_by, action: "visit_confirmed", message: incident.resolution)
    end
    parent = visit.company.incidents.find_by(retry_delivery_run_id: visit.delivery_run_id)
    return unless parent && visit.completed? && visit.delivery_items.all? { |item| item.delivered_quantity == item.planned_quantity } && !parent.terminal?
    parent.update!(status: "resolved", resolved_at: Time.current, resolution: "Reintento completado en la hoja ##{visit.delivery_run_id}.")
    visit.company.workflow_events.create!(incident: parent, user: visit.confirmed_by, action: "retry_completed", message: parent.resolution)
  end

  def self.snapshot(visit)
    { visit_id: visit.id, run_id: visit.delivery_run_id, customer_name: visit.customer_name, customer_address: visit.customer_address, visit_status: visit.status,
      order_ids: visit.delivery_orders.pluck(:id), items: visit.delivery_items.map { |item| item.attributes.slice("id", "product_id", "description", "unit", "planned_quantity", "delivered_quantity") } }
  end
end
