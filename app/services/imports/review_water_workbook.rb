module Imports
  class ReviewWaterWorkbook
    Preview = Data.define(:clients, :routes, :warnings, :errors)

    def initialize(company:, parsed:)
      @company = company
      @parsed = parsed
    end

    def call
      @errors = @parsed.errors.dup
      @warnings = []
      unless @company.water_delivery?
        add_error("ARCHIVO", 1, "Empresa", nil, "La empresa debe ser de reparto de agua.")
        return Preview.new(clients: [], routes: [], warnings: @warnings, errors: @errors)
      end
      if @parsed.clients.empty?
        add_error("CLIENTES", 1, "Clientes", nil, "El archivo no contiene clientes para importar.")
      end
      localities = @company.service_localities.group_by(&:normalized_name)
      drivers = @company.users.where(role: "driver", active: true).to_a.group_by { |user| Locality.normalize_text(user.name) }
      customers = @company.customers.includes(:locality, :customer_schedules, :water_account_entries, :water_container_movements).to_a
      by_code = customers.index_by(&:external_code)
      identities = customers.group_by { |customer| identity(customer.name, customer.street, customer.street_number, customer.locality_id) }
      seen_identities = {}
      clients = @parsed.clients.map do |row|
        data = row[:data]
        code = data["Código cliente"]
        matches = localities[Locality.normalize_text(data["Localidad"])] || []
        locality = matches.one? ? matches.first : nil
        add_error("CLIENTES", row[:row_number], "Localidad", data["Localidad"], "La localidad no pertenece al catálogo o es ambigua.") unless locality
        customer = code.present? ? by_code[code] : nil
        if locality
          number = normalized_number(data["Altura"])
          if number.nil? && data["Altura"].blank? && customer && customer.street == data["Calle"] && customer.locality_id == locality.id
            number = customer.street_number
          end
          key = identity(data["Nombre"], data["Calle"], number, locality.id)
          matches = identities[key] || []
          if matches.any? { |match| match.id != customer&.id } || seen_identities.key?(key)
            add_error("CLIENTES", row[:row_number], "Código cliente", code, "Existe un cliente con la misma identidad; revisá el código.")
          end
          seen_identities[key] = true
        end
        validate_openings(row, customer)
        validate_sizes(row)
        [ "Deuda inicial", "Saldo a favor inicial" ].each do |field|
          amount = data[field]
          if amount.present? && amount.to_d > BigDecimal("9999999999.99")
            add_error("CLIENTES", row[:row_number], field, amount, "El importe supera el máximo admitido.")
          end
        end
        { row: row, customer: customer, locality: locality, action: customer ? :update : :create }
      end
      clients_by_code = clients.index_by { |item| item[:row][:data]["Código cliente"] }
      routes = @parsed.routes.map do |row|
        data = row[:data]
        matches = drivers[Locality.normalize_text(data["Repartidor"])] || []
        driver = matches.one? ? matches.first : nil
        add_error("RECORRIDOS", row[:row_number], "Repartidor", data["Repartidor"], "El repartidor no existe, está inactivo o es ambiguo en la empresa.") unless driver
        client = clients_by_code[data["Código cliente"]]
        weekday = ParseWaterWorkbook::WEEKDAYS[Locality.normalize_text(data["Día de entrega"])]
        schedules = client&.dig(:customer)&.customer_schedules&.select { |s| s.weekday == weekday } || []
        if schedules.many?
          add_error("RECORRIDOS", row[:row_number], "Día de entrega", data["Día de entrega"], "El cliente tiene varias recurrencias para ese día; revisalas manualmente.")
        end
        schedule = schedules.one? ? schedules.first : nil
        date = data["Fecha de próxima visita"]
        if schedule&.ends_on && (date || Date.current) > schedule.ends_on
          add_error("RECORRIDOS", row[:row_number], "Fecha de próxima visita", date, "La recurrencia existente ya terminó o finaliza antes de la próxima visita; revisala manualmente.")
        end
        { row: row, client: client, driver: driver, weekday: weekday, schedule: schedule, action: schedule ? :update : :create }
      end
      check_order_conflicts(routes, customers)
      Preview.new(clients: clients, routes: routes, warnings: @warnings, errors: @errors)
    end

    private

    def identity(name, street, number, locality_id)
      [ name.to_s.downcase.strip, street.to_s.downcase.strip, number.to_s.downcase.strip, locality_id ]
    end

    def normalized_number(value)
      return nil if value.to_s.strip.match?(/\As\/n\z/i)
      value.to_s.strip.presence
    end

    def validate_sizes(row)
      [ 20, 12 ].each do |size|
        next if @company.water_sizes.include?(size)
        [ "Bidones habituales #{size} L", "Envases iniciales #{size} L" ].each do |field|
          value = row[:data][field]
          add_error("CLIENTES", row[:row_number], field, value, "El formato no está habilitado en la empresa.") if value.to_i.positive?
        end
      end
    end

    def validate_openings(row, customer)
      return unless customer
      data = row[:data]
      debt, credit = data.values_at("Deuda inicial", "Saldo a favor inicial")
      if !debt.nil? || !credit.nil?
        entry = customer.water_account_entries.find { |item| item.kind == "opening" }
        amount = debt.to_d - credit.to_d
        if !customer.water_account_opening_known? || (entry&.amount || 0).to_d != amount
          add_error("CLIENTES", row[:row_number], "Deuda inicial", amount, "La apertura no coincide con la registrada o es desconocida; revisala manualmente.")
        end
      end
      [ 20, 12 ].each do |size|
        field = "Envases iniciales #{size} L"
        value = data[field]
        if value.nil?
          @warnings << { sheet: "CLIENTES", row: row[:row_number], column: field, message: "Se conserva el saldo existente." }
          next
        end
        movements = customer.water_container_movements.select { |movement| movement.size_liters == size }
        initial = movements.find { |movement| movement.kind == "initial" }
        opening = initial&.balance_after
        opening = customer.public_send("water_balance_#{size}l") if opening.nil? && movements.empty? && customer.public_send("water_balance_#{size}l_known?")
        if opening.nil? || opening != value
          add_error("CLIENTES", row[:row_number], field, value, "Los envases iniciales no coinciden con una apertura verificable; revisalos manualmente.")
        end
      end
    end

    def check_order_conflicts(routes, customers)
      replaced = routes.filter_map { |item| item[:schedule]&.id }.to_set
      candidates = customers.flat_map do |customer|
        customer.customer_schedules.select { |schedule| schedule.active? && schedule.usual_order.present? && !replaced.include?(schedule.id) }.map do |schedule|
          { driver_id: schedule.usual_driver_id || customer.usual_driver_id, weekday: schedule.weekday,
            order: schedule.usual_order, interval: schedule.interval_weeks, starts_on: schedule.starts_on, ends_on: schedule.ends_on }
        end
      end
      routes.each do |item|
        row = item[:row]
        data = row[:data]
        order = data["Orden habitual"] || item[:schedule]&.usual_order
        next if item[:driver].nil? || item[:weekday].nil? || order.nil?
        interval = Locality.normalize_text(data["Frecuencia"]) == "quincenal" ? 2 : 1
        starts_on = RecurrenceOverlap.start_for(existing_start: item[:schedule]&.starts_on,
          existing_interval: item[:schedule]&.interval_weeks, interval: interval, anchor: data["Fecha de próxima visita"])
        candidate = { driver_id: item[:driver].id, weekday: item[:weekday], order: order,
          interval: interval, starts_on: starts_on, ends_on: item[:schedule]&.ends_on }
        conflict = candidates.any? do |other|
          candidate.values_at(:driver_id, :weekday, :order) == other.values_at(:driver_id, :weekday, :order) &&
            RecurrenceOverlap.possible?(interval_a: candidate[:interval], start_a: candidate[:starts_on], end_a: candidate[:ends_on],
              interval_b: other[:interval], start_b: other[:starts_on], end_b: other[:ends_on], weekday: candidate[:weekday])
        end
        add_error("RECORRIDOS", row[:row_number], "Orden habitual", candidate[:order], "El orden coincide con otro recorrido del repartidor en la misma jornada.") if conflict
        candidates << candidate
      end
    end

    def add_error(sheet, row, column, value, message)
      @errors << { sheet: sheet, row: row, column: column, value: value, message: message }
    end
  end
end
