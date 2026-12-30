module Imports
  class CommitImport
    class InvalidStatusError < StandardError; end
    class AmbiguousIdentityError < StandardError; end

    Result = Struct.new(:created_count, :updated_count, :skipped_count, :protected_locations_count, keyword_init: true)

    def initialize(customer_import)
      @import = customer_import
      @company = customer_import.company
    end

    def call
      created = 0
      updated = 0
      skipped = 0
      protected_locations = 0

      @import.with_lock do
        unless @import.status == "ready_for_review"
          raise InvalidStatusError, "La importación ya fue confirmada o no está lista para confirmar."
        end

        @import.update!(status: "committing")
        if @import.rows.included_rows.any? { |row| row.raw_data["_water_import_error"].present? }
          raise ArgumentError, "Corregí o excluí las filas con saldos iniciales inválidos."
        end
        legacy_row = @import.rows.included_rows.detect { |row| row.raw_data["_parsed"].is_a?(Hash) && row.raw_data["_normalizer_version"] != 1 }
        if legacy_row
          raise ArgumentError, "Fila #{legacy_row.row_number}: volvé a cargar el archivo para revisar los datos con las validaciones actuales."
        end
        invalid_row = @import.rows.included_rows.detect { |row| Array(row.raw_data["_validation_errors"]).any? }
        if invalid_row
          raise ArgumentError, "Fila #{invalid_row.row_number}: #{Array(invalid_row.raw_data['_validation_errors']).join(' ')} Excluí la fila o corregí el archivo."
        end
        load_existing_customers!
        ensure_unique_import_codes!
        load_active_drivers!

        @import.rows.included_rows.includes(:locality).ordered.each do |row|
          if @company.water_delivery?
            [ 20, 12 ].each do |size|
              if !@company.water_sizes.include?(size) && row.public_send("water_usual_#{size}l").to_i.positive?
                raise ArgumentError, "Fila #{row.row_number}: el formato de #{size} L no está habilitado; corregí el consumo habitual o excluí la fila."
              end
            end
          end
          if row.normalized_name.blank? || row.normalized_street.blank? || row.locality.blank?
            if @company.water_delivery?
              raise ArgumentError, "Fila #{row.row_number}: completá nombre, calle y localidad o excluí la fila."
            end
            skipped += 1
            next
          end

          parsed = extract_parsed_metadata(row)
          row_notes = extract_notes(row, parsed)
          driver_id = valid_driver_id(parsed["usual_driver_id"])
          if parsed["usual_driver_id"].present? && driver_id.nil?
            raise ArgumentError, "Fila #{row.row_number}: el repartidor ya no está activo o no pertenece a la empresa."
          end
          packages_count = valid_packages_count(parsed["default_packages_count"])
          weekdays = extract_weekdays(parsed)
          tw = extract_time_window(parsed)

          customer = find_existing_customer(row)

          customer_previously_new = customer.nil?
          if customer
            was_manually_confirmed = customer.location_manually_confirmed?
            previous_identity_key = identity_key(customer.locality_id, customer.name, customer.street, customer.street_number)
            previous_code = customer.external_code

            street_or_locality_changed = customer.street != row.normalized_street || customer.locality_id != row.locality_id
            street_number = row.normalized_street_number.presence
            street_number = nil if explicit_no_number?(row)
            street_number ||= customer.street_number unless street_or_locality_changed || explicit_no_number?(row)

            customer.assign_attributes(
              name: row.normalized_name,
              external_code: row.normalized_external_code.presence || customer.external_code,
              phone: row.normalized_phone.presence || customer.phone,
              street: row.normalized_street,
              street_number: street_number,
              address_details: row.normalized_address_details.presence || customer.address_details,
              locality: row.locality,
              notes: row_notes.presence || customer.notes,
              usual_driver_id: driver_id || customer.usual_driver_id,
              default_packages_count: packages_count || customer.default_packages_count
            )
            if @company.water_delivery?
              customer.water_usual_20l = row.water_usual_20l unless row.water_usual_20l.nil?
              customer.water_usual_12l = row.water_usual_12l unless row.water_usual_12l.nil?
            end

            apply_customer_time_window_attributes(customer, weekdays: weekdays, tw: tw, has_parsed: parsed.key?("time_window_mode") && !customer.customer_schedules.active.exists?)
            address_changed = customer.street_changed? || customer.street_number_changed? || customer.locality_id_changed?
            customer.save!
            @customers_by_identity[previous_identity_key].reject! { |item| item.id == customer.id }
            @customers_by_external_code.delete(previous_code) if previous_code != customer.external_code
            index_customer(customer)

            # Regla crítica: NUNCA sobrescribir latitude, longitude ni location_status
            # si el cliente existente tenía location_manually_confirmed == true.
            if was_manually_confirmed && !address_changed
              protected_locations += 1
            elsif row.latitude.present? && row.longitude.present?
              customer.apply_location!(
                latitude: row.latitude,
                longitude: row.longitude,
                status: row.location_status,
                manual: row.manually_confirmed?,
                precision: row.raw_data["_geocode_precision"]
              )
            elsif address_changed
              customer.apply_location!(
                latitude: nil,
                longitude: nil,
                status: "unlocated",
                manual: false
              )
            end

            sync_customer_schedules!(customer, parsed: parsed, weekdays: weekdays, tw: tw)
            updated += 1
          else
            customer_attrs = {
              name: row.normalized_name,
              external_code: row.normalized_external_code.presence,
              phone: row.normalized_phone.presence,
              street: row.normalized_street,
              street_number: row.normalized_street_number.presence,
              address_details: row.normalized_address_details.presence,
              locality: row.locality,
              notes: row_notes,
              usual_driver_id: driver_id,
              default_packages_count: packages_count,
              water_usual_20l: row.water_usual_20l || 0,
              water_usual_12l: row.water_usual_12l || 0,
              container_note: [ ("#{row.water_initial_20l} bidones de 20 L" unless row.water_initial_20l.nil?),
                ("#{row.water_initial_12l} bidones de 12 L" unless row.water_initial_12l.nil?) ].compact.join(", ").presence,
              latitude: row.latitude,
              longitude: row.longitude,
              location_status: row.latitude.present? ? row.location_status : "unlocated",
              location_precision: row.latitude.present? ? (row.manually_confirmed? ? "manual" : row.raw_data["_geocode_precision"]) : nil,
              location_manually_confirmed: row.manually_confirmed? && row.latitude.present?,
              location_confirmed_at: (row.location_status == "confirmed" && row.latitude.present?) ? Time.current : nil
            }

            customer = @company.customers.new(customer_attrs)
            apply_customer_time_window_attributes(customer, weekdays: weekdays, tw: tw, has_parsed: parsed.key?("time_window_mode"))
            customer.save!
            index_customer(customer)

            sync_customer_schedules!(customer, parsed: parsed, weekdays: weekdays, tw: tw)
            created += 1
          end

          row.update!(customer: customer)
          if @company.water_delivery?
            apply_water_opening!(customer, row, new_customer: customer_previously_new)
            apply_container_openings!(customer, row, new_customer: customer_previously_new)
          end
        end

        @import.update!(status: "completed", completed_at: Time.current)
      end

      if created.positive? || updated.positive?
        date = Time.current.in_time_zone(@company.time_zone).to_date
        ActiveRecord.after_all_transactions_commit do
          PrepareDeliveryDayJob.perform_later(@company.id, date.iso8601)
        end
      end

      Result.new(
        created_count: created,
        updated_count: updated,
        skipped_count: skipped,
        protected_locations_count: protected_locations
      )
    rescue InvalidStatusError
      raise
    rescue StandardError => e
      @import.update!(status: "ready_for_review", error_message: e.message)
      raise
    end

    private

    def apply_container_openings!(customer, row, new_customer:)
      [ 20, 12 ].each do |size|
        quantity = row.public_send("water_initial_#{size}l")
        next if quantity.nil?
        type = @company.returnable_container_types.find_or_create_by!(historical_key: "water_#{size}l") do |record|
          record.name = "Bidón #{size} L"
        end
        balance = customer.customer_container_balances.find_by(returnable_container_type: type)
        if balance&.opening_known?
          raise ArgumentError, "Fila #{row.row_number}: la cantidad inicial de #{size} L difiere del saldo confirmado." unless balance.quantity == quantity
          next
        end
        if !new_customer && customer.water_container_movements.where(returnable_container_type: type).exists?
          raise ArgumentError, "Fila #{row.row_number}: ya hay movimientos de #{size} L; confirmá el saldo real manualmente."
        end
        balance ||= customer.customer_container_balances.new(company: @company, returnable_container_type: type,
          quantity: 0, opening_known: false)
        before = balance.quantity
        balance.ledger_write = true
        balance.update!(quantity: quantity, opening_known: true)
        customer.water_container_movements.create!(company: @company, returnable_container_type: type,
          size_liters: size, actor: @import.uploaded_by, kind: "initial", delta: quantity - before,
          balance_before: before, balance_after: quantity,
          reason: "Cantidad inicial de importación ##{@import.id}, fila #{row.row_number}")
      end
    end

    def apply_water_opening!(customer, row, new_customer:)
      return if row.water_opening_debt.nil? && row.water_opening_credit.nil?

      amount = row.water_opening_debt.to_d - row.water_opening_credit.to_d
      existing_opening = customer.water_account_entries.find_by(kind: "opening")
      if customer.water_account_opening_known?
        if (existing_opening&.amount || 0).to_d != amount
          raise ArgumentError, "Fila #{row.row_number}: la apertura difiere de la ya confirmada; registrá un ajuste justificado."
        end
        return
      end
      unless new_customer
        raise ArgumentError, "Fila #{row.row_number}: la apertura desconocida de un cliente existente requiere revisión manual."
      end
      if customer.water_account_entries.exists?
        raise ArgumentError, "Fila #{row.row_number}: el cliente ya tiene movimientos; revisá la apertura manualmente."
      end

      customer.with_lock do
        if amount != 0
          customer.water_account_entries.create!(company: @company, actor: @import.uploaded_by,
            kind: "opening", amount: amount,
            reason: "Apertura importación ##{@import.id}, fila #{row.row_number}")
        end
        customer.update!(water_account_opening_known: true)
      end
    end

    def load_existing_customers!
      @customers_by_identity = Hash.new { |hash, key| hash[key] = [] }
      @customers_by_external_code = {}

      @company.customers.includes(:customer_schedules).find_each do |customer|
        index_customer(customer)
      end
    end

    def load_active_drivers!
      @active_driver_ids = @company.users.where(role: "driver", active: true).pluck(:id).to_set
    end

    def index_customer(customer)
      return if customer.locality_id.blank? || customer.name.blank? || customer.street.blank?

      key = identity_key(customer.locality_id, customer.name, customer.street, customer.street_number)
      @customers_by_identity[key] << customer unless @customers_by_identity[key].any? { |item| item.id == customer.id }
      @customers_by_external_code[customer.external_code] = customer if customer.external_code.present?
    end

    def identity_key(locality_id, name, street, street_number)
      [ locality_id, name.to_s.downcase.strip, street.to_s.downcase.strip, street_number.to_s.downcase.strip ]
    end

    def find_existing_customer(row)
      code = row.normalized_external_code.to_s.strip.presence
      if row.customer_id.present?
        selected = @company.customers.find_by(id: row.customer_id)
        raise AmbiguousIdentityError, "Fila #{row.row_number}: el cliente seleccionado no pertenece a la empresa" unless selected
        if code && selected.external_code.present? && selected.external_code != code
          raise AmbiguousIdentityError, "Fila #{row.row_number}: el código no coincide con el cliente seleccionado"
        end
        return selected
      end
      return @customers_by_external_code[code] if code && @customers_by_external_code.key?(code)

      key = identity_key(row.locality_id, row.normalized_name, row.normalized_street, row.normalized_street_number)
      matches = @customers_by_identity[key]
      if matches.size > 1 || (code && matches.any?)
        raise AmbiguousIdentityError, "Fila #{row.row_number}: identidad ambigua; elegí el cliente existente o excluí la fila"
      end
      matches.first
    end

    def ensure_unique_import_codes!
      codes = @import.rows.included_rows.where.not(normalized_external_code: [ nil, "" ]).pluck(:normalized_external_code).map(&:strip)
      duplicate = codes.tally.find { |_code, count| count > 1 }&.first
      raise AmbiguousIdentityError, "El código externo #{duplicate} aparece más de una vez en la planilla" if duplicate

      uncoded_keys = @import.rows.included_rows.where(normalized_external_code: [ nil, "" ], customer_id: nil)
        .where.not(normalized_name: nil, normalized_street: nil, locality_id: nil)
        .map { |row| identity_key(row.locality_id, row.normalized_name, row.normalized_street, row.normalized_street_number) }
      raise AmbiguousIdentityError, "Hay filas sin código con identidad idéntica. Vinculá cada una o excluí duplicados." if uncoded_keys.uniq.size != uncoded_keys.size
    end

    def explicit_no_number?(row)
      row.raw_data.any? do |key, value|
        header = Locality.normalize_text(key).tr(" ", "_")
        (Imports::ParseSpreadsheet::HEADER_ALIASES[:street].include?(header) && value.to_s.match?(/\bs\/n\s*\z/i)) ||
          (Imports::ParseSpreadsheet::HEADER_ALIASES[:street_number].include?(header) && value.to_s.strip.match?(/\As\/n\z/i))
      end
    end

    def extract_parsed_metadata(row)
      raw = row.raw_data.is_a?(Hash) ? row.raw_data["_parsed"] : nil
      raw.is_a?(Hash) ? raw : {}
    end

    def extract_notes(row, parsed)
      return parsed["notes"].strip if parsed["notes"].to_s.strip.present?
      return nil unless row.raw_data.is_a?(Hash)

      (
        row.raw_data["notes"] ||
        row.raw_data["notas"] ||
        row.raw_data["Observaciones"] ||
        row.raw_data["observaciones"]
      ).to_s.strip.presence
    end

    def valid_driver_id(raw_id)
      return nil if raw_id.blank?

      id = raw_id.to_i
      @active_driver_ids.include?(id) ? id : nil
    end

    def valid_packages_count(raw_val)
      return nil if raw_val.nil? || raw_val.to_s.strip.blank?

      val = raw_val.to_i
      val >= 0 ? val : nil
    end

    def extract_weekdays(parsed)
      Array(parsed["weekdays"]).map(&:to_i).select { |d| d.between?(1, 7) }.uniq.sort
    end

    def extract_time_window(parsed)
      mode = parsed["time_window_mode"].to_s
      mode = "any" unless TimeWindowable::TIME_WINDOW_MODES.include?(mode)

      pref = mode == "preferred" ? parsed["preferred_time"].to_s.strip.presence : nil
      ws = mode == "window" ? parsed["window_start"].to_s.strip.presence : nil
      we = mode == "window" ? parsed["window_end"].to_s.strip.presence : nil

      if mode == "preferred" && pref.blank?
        mode = "any"
      elsif mode == "window" && (ws.blank? || we.blank? || we <= ws)
        mode = "any"
        ws = nil
        we = nil
      end

      { mode: mode, preferred_time: pref, window_start: ws, window_end: we }
    end

    def apply_customer_time_window_attributes(customer, weekdays:, tw:, has_parsed:)
      return unless has_parsed

      if weekdays.any?
        customer.time_window_mode = "any"
        customer.preferred_time = nil
        customer.window_start = nil
        customer.window_end = nil
      else
        customer.time_window_mode = tw[:mode]
        customer.preferred_time = tw[:preferred_time]
        customer.window_start = tw[:window_start]
        customer.window_end = tw[:window_end]
      end
    end

    def sync_customer_schedules!(customer, parsed:, weekdays:, tw:)
      return unless weekdays.any? || parsed.key?("interval_weeks") || parsed.key?("time_window_mode") || parsed.key?("next_visit")

      existing_by_day = customer.customer_schedules.index_by(&:weekday)
      days = weekdays.any? ? weekdays : existing_by_day.values.select(&:active?).map(&:weekday)
      if days.empty? && (parsed.key?("interval_weeks") || parsed.key?("next_visit"))
        raise ArgumentError, "Indicá los días de entrega para configurar la recurrencia."
      end
      anchor = parsed["next_visit"].present? ? Date.iso8601(parsed["next_visit"]) : nil
      if anchor && days.any? && !days.include?(anchor.cwday)
        raise ArgumentError, "La fecha de próxima visita no coincide con los días de entrega."
      end
      days.each do |day|
        sched = existing_by_day[day] || customer.customer_schedules.new(company: @company, weekday: day)
        if !sched.persisted? && parsed["interval_weeks"].blank? && existing_by_day.values.any? { |existing| existing.active? && existing.interval_weeks == 2 }
          raise ArgumentError, "Indicá la frecuencia y próxima visita para agregar un día a una recurrencia quincenal."
        end
        interval = parsed["interval_weeks"] || (sched.persisted? ? sched.interval_weeks : 1)
        if interval == 2 && anchor.nil? && (!sched.persisted? || sched.interval_weeks != 2)
          raise ArgumentError, "La recurrencia quincenal necesita una fecha de próxima visita para determinar el ciclo."
        end
        sched.interval_weeks = interval
        if anchor
          sched.starts_on = anchor.beginning_of_week + (day - 1).days
          sched.starts_on += (interval * 7).days if sched.starts_on < anchor
        end
        sched.starts_on ||= Date.current
        if parsed.key?("time_window_mode")
          sched.time_window_mode = tw[:mode]
          sched.preferred_time = tw[:preferred_time]
          sched.window_start = tw[:window_start]
          sched.window_end = tw[:window_end]
        end
        sched.active = true
        sched.save!
      end
    end
  end
end
