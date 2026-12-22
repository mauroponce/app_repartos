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
          packages_count = valid_packages_count(parsed["default_packages_count"])
          weekdays = extract_weekdays(parsed)
          interval_weeks = parsed["interval_weeks"].to_i == 2 ? 2 : 1
          tw = extract_time_window(parsed)

          customer = find_existing_customer(row)

          if customer
            was_manually_confirmed = customer.location_manually_confirmed?
            previous_identity_key = identity_key(customer.locality_id, customer.name, customer.street, customer.street_number)
            previous_code = customer.external_code

            customer.assign_attributes(
              name: row.normalized_name,
              external_code: row.normalized_external_code.presence || customer.external_code,
              phone: row.normalized_phone.presence || customer.phone,
              street: row.normalized_street,
              street_number: row.normalized_street_number.presence,
              address_details: row.normalized_address_details.presence || customer.address_details,
              locality: row.locality,
              notes: customer.notes.presence || row_notes,
              usual_driver_id: driver_id || customer.usual_driver_id,
              default_packages_count: packages_count || customer.default_packages_count
            )
            if @company.water_delivery?
              customer.water_usual_20l = row.water_usual_20l unless row.water_usual_20l.nil?
              customer.water_usual_12l = row.water_usual_12l unless row.water_usual_12l.nil?
            end

            apply_customer_time_window_attributes(customer, weekdays: weekdays, tw: tw, has_parsed: parsed.present?)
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
                manual: row.manually_confirmed?
              )
            elsif address_changed
              customer.apply_location!(
                latitude: nil,
                longitude: nil,
                status: "unlocated",
                manual: false
              )
            end

            sync_customer_schedules!(customer, weekdays: weekdays, interval_weeks: interval_weeks, tw: tw) if parsed.key?("weekdays")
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
              water_balance_20l_known: !@company.water_delivery? || !row.water_initial_20l.nil?,
              water_balance_12l_known: !@company.water_delivery? || !row.water_initial_12l.nil?,
              latitude: row.latitude,
              longitude: row.longitude,
              location_status: row.latitude.present? ? row.location_status : "unlocated",
              location_manually_confirmed: row.manually_confirmed? && row.latitude.present?,
              location_confirmed_at: (row.location_status == "confirmed" && row.latitude.present?) ? Time.current : nil
            }

            customer = @company.customers.new(customer_attrs)
            apply_customer_time_window_attributes(customer, weekdays: weekdays, tw: tw, has_parsed: true)
            customer.save!
            index_customer(customer)

            sync_customer_schedules!(customer, weekdays: weekdays, interval_weeks: interval_weeks, tw: tw) if weekdays.any?
            created += 1
          end

          row.update!(customer: customer)
          apply_water_opening!(customer, row) if @company.water_delivery?
          if @company.water_enabled? && !customer.water_container_movements.where.not(kind: "initial").exists?
            { 20 => row.water_initial_20l, 12 => row.water_initial_12l }.each do |size, balance|
              next if balance.nil?

              Water::AdjustBalance.new(customer: customer, size_liters: size, new_balance: balance,
                actor: @import.uploaded_by, reason: "Saldo inicial de importación ##{@import.id}", kind: "initial").call
            end
          end
        end

        @import.update!(status: "completed", completed_at: Time.current)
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

    def apply_water_opening!(customer, row)
      return if row.water_opening_debt.nil? && row.water_opening_credit.nil?

      amount = row.water_opening_debt.to_d - row.water_opening_credit.to_d
      existing_opening = customer.water_account_entries.find_by(kind: "opening")
      if customer.water_account_opening_known?
        if (existing_opening&.amount || 0).to_d != amount
          raise ArgumentError, "Fila #{row.row_number}: la apertura difiere de la ya confirmada; registrá un ajuste justificado."
        end
        return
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

    def sync_customer_schedules!(customer, weekdays:, interval_weeks:, tw:)
      existing_by_day = customer.customer_schedules.index_by(&:weekday)

      weekdays.each do |day|
        sched = existing_by_day[day] || customer.customer_schedules.new(
          company: @company,
          weekday: day,
          starts_on: Date.current
        )
        sched.interval_weeks = interval_weeks
        sched.starts_on ||= Date.current
        sched.time_window_mode = tw[:mode]
        sched.preferred_time = tw[:preferred_time]
        sched.window_start = tw[:window_start]
        sched.window_end = tw[:window_end]
        sched.active = true
        sched.save!
      end

      (existing_by_day.keys - weekdays).each do |removed_day|
        sched = existing_by_day[removed_day]
        sched.update!(active: false) if sched.active?
      end
    end
  end
end
