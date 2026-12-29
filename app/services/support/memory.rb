module Support
  class Memory
    OPEN_STATUSES = %w[pending analyzing developing implemented pending_validation].freeze

    def self.search(query)
      term = query.to_s.strip
      return [] if term.blank?

      ids = []
      ids << term.to_i if term.match?(/\A\d+\z/)
      escaped = ActiveRecord::Base.sanitize_sql_like(term)
      ids.concat(Company.where("name ILIKE ?", "%#{escaped}%").limit(20).pluck(:id))
      ids.concat(CompanyContact.where("email = ?", term.downcase).pluck(:company_id))
      digits = CompanyContact.normalize_phone(term)
      ids.concat(CompanyContact.where(normalized_phone: digits).pluck(:company_id)) if digits.length >= 8
      ids.concat(User.where("LOWER(email_address) = ?", term.downcase).where.not(company_id: nil).pluck(:company_id))
      if digits.length >= 8
        ids.concat(User.where.not(company_id: nil).where("regexp_replace(phone, '[^0-9]', '', 'g') LIKE ?", "%#{digits.last(8)}")
          .pluck(:company_id, :phone).filter_map { |company_id, phone| company_id if CompanyContact.normalize_phone(phone) == digits })
      end
      Company.where(id: ids.uniq).order(:id).limit(20).map do |company|
        { id: company.id, name: company.name, contacts: company.company_contacts.limit(10).map { |c| { id: c.id, name: c.name, phone: c.phone, email: c.email } } }
      end
    end

    def self.context(company, query: nil)
      cases = company.support_cases
      related = if query.present?
        escaped = ActiveRecord::Base.sanitize_sql_like(query.to_s.strip)
        cases.where("title ILIKE :q OR description ILIKE :q OR id IN (SELECT support_case_id FROM support_case_events WHERE company_id = :company_id AND content ILIKE :q)",
          q: "%#{escaped}%", company_id: company.id).order(last_activity_at: :desc).limit(10)
      else
        cases.where(status: OPEN_STATUSES).order(last_activity_at: :desc).limit(15)
      end
      { company: { id: company.id, name: company.name, summary: company.support_summary },
        open_cases: cases.where(status: OPEN_STATUSES).order(last_activity_at: :desc).limit(15).map { |c| case_brief(c) },
        related_cases: related.map { |c| case_brief(c) } }
    end

    def self.case_brief(record)
      { id: record.id, title: record.title, kind: record.kind, status: record.status,
        scope: record.scope, product_area: record.product_area, last_activity_at: record.last_activity_at }
    end

    def self.create_case(company:, message:, actor:, user: nil, **attrs)
      raise ArgumentError, "Falta el mensaje" if message.blank?
      key = attrs[:request_key].presence || Digest::SHA256.hexdigest([company.id, attrs[:origin], message, Date.current].join("|"))
      if (existing = company.support_cases.find_by(request_key: key))
        raise ArgumentError, "La clave de solicitud ya se usó con otro mensaje" if existing.description != message
        return existing
      end

      SupportCase.transaction do
        now = Time.current
        record = company.support_cases.create!(title: attrs[:title].presence || message.to_s.lines.first.to_s.strip.truncate(120),
          description: message, company_contact_id: attrs[:company_contact_id], related_case_id: attrs[:related_case_id],
          kind: attrs[:kind].presence || "incident", origin: attrs[:origin].presence || "internal",
          priority: attrs[:priority].presence || "normal", scope: attrs[:scope].presence || "company",
          product_area: attrs[:product_area], assignee_id: attrs[:assignee_id], request_key: key, opened_at: now, last_activity_at: now)
        add_event(record, kind: "original_message", content: message, actor: actor, user: user)
        record
      end
    rescue ActiveRecord::RecordNotUnique
      existing = company.support_cases.find_by!(request_key: key)
      raise ArgumentError, "La clave de solicitud ya se usó con otro mensaje" if existing.description != message
      existing
    end

    def self.add_event(record, kind:, content:, actor:, user: nil, operation_id: nil, reference: nil, metadata: {})
      if operation_id.present? && (existing = record.events.find_by(operation_id: operation_id))
        raise ArgumentError, "La operación ya se usó con otro contenido" if existing.kind != kind || existing.content != content
        return existing
      end

      SupportCase.transaction do
        event = record.events.create!(company: record.company, kind: kind, content: content, actor: actor,
          user: user, operation_id: operation_id.presence, reference: reference, metadata: metadata,
          occurred_at: Time.current)
        record.update!(last_activity_at: event.occurred_at)
        event
      end
    rescue ActiveRecord::RecordNotUnique
      existing = record.events.find_by!(operation_id: operation_id)
      raise ArgumentError, "La operación ya se usó con otro contenido" if existing.kind != kind || existing.content != content
      existing
    end

    def self.change_status(record, status:, actor:, user: nil)
      raise ArgumentError, "Estado inválido" unless SupportCase::STATUSES.include?(status)
      return record if record.status == status

      SupportCase.transaction do
        old_status = record.status
        record.update!(status: status, resolved_at: %w[resolved closed].include?(status) ? Time.current : nil)
        add_event(record, kind: "status_change", content: "#{SupportCase::STATUS_LABELS.fetch(old_status)} → #{SupportCase::STATUS_LABELS.fetch(status)}", actor: actor, user: user)
        record
      end
    end

    def self.classify(record, actor:, user: nil, **attrs)
      allowed = attrs.slice(:kind, :priority, :scope, :product_area, :related_case_id, :company_contact_id, :assignee_id)
      SupportCase.transaction do
        record.assign_attributes(allowed)
        if record.changed?
          changes = record.changes.transform_values { |before, after| { before: before, after: after } }
          record.save!
          add_event(record, kind: "action", content: "Clasificación actualizada: #{changes.to_json}", actor: actor, user: user)
        end
        record
      end
    end

    def self.reusable(query)
      escaped = ActiveRecord::Base.sanitize_sql_like(query.to_s.strip)
      return [] if escaped.blank?
      SupportCase.where(scope: %w[configuration product improvement])
        .where("title ILIKE :q OR description ILIKE :q OR product_area ILIKE :q", q: "%#{escaped}%")
        .order(last_activity_at: :desc).limit(10).map do |record|
          { case_id: record.id, title: record.title, scope: record.scope, product_area: record.product_area,
            references: record.events.where(kind: %w[code_change deployment]).where.not(reference: nil).limit(5).pluck(:reference) }
        end
    end
  end
end
