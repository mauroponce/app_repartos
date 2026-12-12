require "csv"
require "digest"

class PlatformProspectImporter
  FIELDS = {
    "name" => [ "Empresa", "empresa", "nombre", "nombre comercial" ],
    "website" => [ "Web", "web", "sitio web", "url" ],
    "industry" => [ "Rubro", "rubro", "actividad" ],
    "first_contact_on" => [ "Fecha de contacto", "fecha de contacto" ],
    "locality" => [ "Localidad", "localidad", "ciudad" ],
    "public_evidence" => [ "Evidencia pública", "evidencia pública", "evidencia" ],
    "declared_fleet_text" => [ "Flota declarada", "flota declarada" ],
    "province" => [ "Provincia", "provincia" ],
    "email" => [ "Email", "email", "correo" ],
    "phone" => [ "Teléfono", "teléfono", "telefono" ],
    "cuit" => [ "CUIT", "cuit" ]
  }.freeze

  def self.read(upload, admin:)
    raise ArgumentError, "Elegí un archivo CSV o XLSX de hasta 5 MB." if upload.blank? || upload.size > 5.megabytes
    extension = File.extname(upload.original_filename).downcase
    raise ArgumentError, "El archivo debe ser CSV o XLSX." unless extension.in?(%w[.csv .xlsx])
    content = upload.read
    digest = Digest::SHA256.hexdigest(content)
    existing = PlatformProspectImport.find_by(sha256: digest)
    return existing if existing
    cells = if extension == ".csv"
      CSV.parse(content.force_encoding("UTF-8").delete_prefix("\uFEFF"))
    else
      Tempfile.create([ "prospects", ".xlsx" ]) do |file|
        file.binmode
        file.write(content)
        file.flush
        book = Roo::Excelx.new(file.path)
        sheet = book.sheet(0)
        raise ArgumentError, "El límite es de 10.000 filas." if sheet.last_row > 10_001
        raise ArgumentError, "El archivo tiene demasiadas columnas." if sheet.last_column > 100
        (1..sheet.last_row).map { |number| sheet.row(number) }
      end
    end
    raise ArgumentError, "El archivo no tiene encabezados y datos." if cells.size < 2
    raise ArgumentError, "El límite es de 10.000 filas." if cells.size > 10_001
    headers = cells.first.map { |cell| cell.to_s.strip }
    raise ArgumentError, "Faltan encabezados." if headers.all?(&:blank?)
    mapping = FIELDS.transform_values do |names|
      index = headers.index { |header| names.any? { |name| PlatformProspect.normalize_name(header) == PlatformProspect.normalize_name(name) } }
      index&.to_s
    end.compact
    PlatformProspectImport.transaction do
      batch = PlatformProspectImport.create!(platform_admin: admin, filename: upload.original_filename, state: "mapping", sha256: digest,
        headers: headers, mapping: mapping)
      cells.drop(1).each_with_index do |row, index|
        next if row.all? { |cell| cell.to_s.blank? }
        batch.rows.create!(number: index + 2, cells: row.map(&:to_s))
      end
      batch
    end
  rescue ActiveRecord::RecordNotUnique
    PlatformProspectImport.find_by!(sha256: digest)
  end

  def self.prepare(batch, mapping)
    mapping = (mapping.respond_to?(:permit) ? mapping.permit(*FIELDS.keys).to_h : mapping.to_h).stringify_keys.slice(*FIELDS.keys).transform_values(&:to_s).reject { |_key, value| value.blank? }
    raise ArgumentError, "Mapeá la columna Empresa." unless mapping.key?("name")
    raise ArgumentError, "Revisá las columnas seleccionadas." unless mapping.values.all? { |index| index.match?(/\A\d+\z/) && index.to_i < batch.headers.size }
    raise ArgumentError, "Cada columna debe mapearse una sola vez." unless mapping.values.uniq.size == mapping.values.size
    batch.with_lock do
      raise ArgumentError, "El lote ya fue confirmado." if batch.state == "completed"
      batch.update!(mapping: mapping, state: "review")
      seen = {}
      batch.rows.order(:number).find_each do |row|
        data = mapping.transform_values { |index| row.cells[index.to_i].to_s.strip.presence }.compact
        if data["first_contact_on"].present?
          begin
            value = data["first_contact_on"]
            data["first_contact_on"] = (value.match?(%r{\A\d{1,2}/\d{1,2}/\d{4}\z}) ? Date.strptime(value, "%d/%m/%Y") : Date.iso8601(value)).iso8601
          rescue Date::Error
            row.update!(data: data, state: "error", issue: "Fecha de contacto inválida.", platform_prospect: nil)
            next
          end
        end
        prospect = PlatformProspect.new(data)
        if !prospect.valid?
          row.update!(data: data, state: "error", issue: prospect.errors.full_messages.to_sentence, platform_prospect: nil)
          next
        end
        keys = identity_keys(prospect)
        previous = keys.filter_map { |key| seen[key] }.uniq
        if previous.any?
          row.update!(data: data, state: "ambiguous", issue: "Posible coincidencia con la fila #{previous.first} del archivo.", platform_prospect: nil)
          batch.rows.where(number: previous, state: "new").update_all(state: "ambiguous", issue: "Posible coincidencia dentro del archivo.")
          next
        end
        keys.each { |key| seen[key] = row.number }
        matches = possible_matches(prospect)
        state = match_state(prospect, matches)
        row.update!(data: data, state: state, issue: matches.any? ? "Posible coincidencia: #{matches.map(&:name).join(', ')}" : nil,
          platform_prospect: state == "existing" ? matches.first : nil)
      end
      batch.update!(summary: batch.rows.group(:state).count)
    end
    batch
  end

  def self.confirm(batch)
    PlatformProspectImport.transaction do
      # Serializa confirmaciones para que dos lotes no creen el mismo prospecto simultáneamente.
      ActiveRecord::Base.connection.execute("SELECT pg_advisory_xact_lock(78122, 1)")
      batch.lock!
      return batch if batch.state == "completed"
      raise ArgumentError, "Primero revisá el mapeo." unless batch.state == "review"
      batch.rows.order(:number).each do |row|
        next unless row.state == "new"
        prospect = PlatformProspect.new(row.data)
        unless prospect.valid?
          row.update!(state: "error", issue: prospect.errors.full_messages.to_sentence)
          next
        end
        matches = possible_matches(prospect)
        if matches.any?
          state = match_state(prospect, matches)
          row.update!(state: state, issue: "Coincidencia encontrada al confirmar.",
            platform_prospect: state == "existing" ? matches.first : nil)
        else
          begin
            PlatformProspect.transaction(requires_new: true) { prospect.save! }
            row.update!(state: "created", platform_prospect: prospect)
          rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotUnique
            row.update!(state: "error", issue: prospect.errors.full_messages.to_sentence.presence || "Conflicto de datos al confirmar.")
          end
        end
      end
      batch.update!(state: "completed", summary: batch.rows.group(:state).count)
    end
    batch
  end

  def self.possible_matches(prospect)
    clauses = []
    values = {}
    if prospect.cuit.present?
      clauses << "cuit = :cuit"
      values[:cuit] = prospect.cuit
    end
    if prospect.email.present?
      clauses << "email = :email"
      values[:email] = prospect.email
    end
    if prospect.phone.present?
      clauses << "phone = :phone"
      values[:phone] = prospect.phone
    end
    if prospect.corporate_domain.present?
      clauses << "corporate_domain = :domain"
      values[:domain] = prospect.corporate_domain
    end
    if prospect.locality.present?
      clauses << "normalized_name = :name AND lower(locality) = :locality"
      values[:name] = prospect.normalized_name
      values[:locality] = prospect.locality.downcase
    else
      clauses << "normalized_name = :name"
      values[:name] = prospect.normalized_name
    end
    return [] if clauses.empty?
    PlatformProspect.where(clauses.map { |clause| "(#{clause})" }.join(" OR "), values).limit(10).to_a
  end

  def self.match_state(prospect, matches)
    return "new" if matches.empty?
    return "ambiguous" unless matches.one?
    match = matches.first
    return "ambiguous" if prospect.cuit.present? && match.cuit.present? && prospect.cuit != match.cuit
    strong = (prospect.cuit.present? && match.cuit == prospect.cuit && match.normalized_name == prospect.normalized_name) ||
      (prospect.locality.present? && match.normalized_name == prospect.normalized_name && match.locality.to_s.casecmp?(prospect.locality))
    strong ? "existing" : "ambiguous"
  end

  def self.identity_keys(prospect)
    keys = []
    keys << [ :cuit, prospect.cuit ] if prospect.cuit.present?
    keys << [ :email, prospect.email ] if prospect.email.present?
    phone_digits = prospect.phone.to_s.gsub(/\D/, "")
    keys << [ :phone, phone_digits ] if phone_digits.present?
    keys << [ :domain, prospect.corporate_domain ] if prospect.corporate_domain.present?
    keys << [ :name_locality, prospect.normalized_name, prospect.locality.to_s.downcase ] if prospect.locality.present?
    keys << [ :name, prospect.normalized_name ] if prospect.locality.blank?
    keys
  end
end
