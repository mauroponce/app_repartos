module Imports
  class CommitWaterWorkbook
    class InvalidPreview < StandardError
      attr_reader :errors

      def initialize(errors)
        @errors = errors
        super("La importación tiene errores; revisá los datos antes de confirmar.")
      end
    end

    def initialize(company:, parsed:, actor:)
      @company = company
      @parsed = parsed
      @actor = actor
    end

    def call
      unless @actor&.admin? && @actor.active? && @actor.company_id == @company.id
        raise ArgumentError, "Sólo administración activa de la empresa puede confirmar la importación."
      end

      @company.with_lock do
        preview = ReviewWaterWorkbook.new(company: @company, parsed: @parsed).call
        raise InvalidPreview, preview.errors if preview.errors.any?

        batch = @company.customer_imports.create!(uploaded_by: @actor, status: "ready_for_review", total_rows: preview.clients.size)
        preview.clients.each do |item|
          row = item[:row]
          data = row[:data]
          batch.rows.create!(company: @company, customer: item[:customer], row_number: row[:row_number],
            normalized_external_code: data["Código cliente"], normalized_name: data["Nombre"],
            normalized_phone: data["Teléfono"], normalized_street: data["Calle"],
            normalized_street_number: normalized_number(data["Altura"]),
            normalized_address_details: data["Detalles del domicilio"], locality: item[:locality],
            water_usual_20l: data["Bidones habituales 20 L"], water_usual_12l: data["Bidones habituales 12 L"],
            water_initial_20l: data["Envases iniciales 20 L"], water_initial_12l: data["Envases iniciales 12 L"],
            water_opening_debt: data["Deuda inicial"], water_opening_credit: data["Saldo a favor inicial"],
            raw_data: data.merge("_parsed" => {}, "_normalizer_version" => 1), location_status: "unlocated")
        end
        result = CommitImport.new(batch).call
        customers = batch.rows.includes(:customer).index_by { |row| row.normalized_external_code }
        preview.routes.each do |item|
          customer = customers.fetch(item[:row][:data]["Código cliente"]).customer
          save_schedule!(customer, item)
        end
        { import: batch, customers: result, schedules: preview.routes.size }
      end
    end

    private

    def normalized_number(value)
      return nil if value.to_s.strip.match?(/\As\/n\z/i)
      value.to_s.strip.presence
    end

    def save_schedule!(customer, item)
      data = item[:row][:data]
      schedule = item[:schedule] || customer.customer_schedules.new(company: @company, weekday: item[:weekday])
      interval = Locality.normalize_text(data["Frecuencia"]) == "quincenal" ? 2 : 1
      schedule.starts_on = RecurrenceOverlap.start_for(existing_start: schedule.starts_on,
        existing_interval: schedule.interval_weeks, interval: interval, anchor: data["Fecha de próxima visita"])
      schedule.interval_weeks = interval
      schedule.usual_driver = item[:driver]
      schedule.usual_order = data["Orden habitual"] unless data["Orden habitual"].nil?
      if data["Franja horaria"].present?
        @window_normalizer ||= AddressNormalizer.new(company: @company)
        window = @window_normalizer.parse_time_window(data["Franja horaria"])
        schedule.time_window_mode = window[:time_window_mode]
        schedule.preferred_time = window[:preferred_time]
        schedule.window_start = window[:window_start]
        schedule.window_end = window[:window_end]
      end
      schedule.active = true
      schedule.save!
    end
  end
end
