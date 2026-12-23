require "roo"
require "tempfile"

module Imports
  # Valida el contrato de dos hojas sin guardar clientes ni recorridos.
  class ParseWaterWorkbook
    CLIENT_HEADERS = [ "Código cliente", "Nombre", "Teléfono", "Calle", "Altura", "Localidad",
      "Detalles del domicilio", "Observaciones", "Bidones habituales 20 L", "Bidones habituales 12 L",
      "Envases iniciales 20 L", "Envases iniciales 12 L", "Deuda inicial", "Saldo a favor inicial" ].freeze
    ROUTE_HEADERS = [ "Código cliente", "Repartidor", "Día de entrega", "Frecuencia",
      "Fecha de próxima visita", "Orden habitual", "Franja horaria" ].freeze
    WEEKDAYS = { "lunes" => 1, "martes" => 2, "miercoles" => 3, "jueves" => 4,
      "viernes" => 5, "sabado" => 6, "domingo" => 7 }.freeze
    Result = Data.define(:clients, :routes, :errors)

    def initialize(io:)
      @io = io
      @errors = []
    end

    def call
      @errors = []
      @io.rewind if @io.respond_to?(:rewind)
      Tempfile.create([ "agua_", ".xlsx" ], binmode: true) do |file|
        IO.copy_stream(@io, file, 5.megabytes + 1)
        raise ArgumentError, "El archivo supera los 5 MB." if file.size > 5.megabytes
        file.flush
        workbook = Roo::Excelx.new(file.path)
        unless workbook.sheets == %w[CLIENTES RECORRIDOS INSTRUCCIONES]
          error("ARCHIVO", 1, "Hojas", workbook.sheets.join(", "), "El archivo debe tener CLIENTES, RECORRIDOS e INSTRUCCIONES en ese orden.")
        end
        clients = read_sheet(workbook, "CLIENTES", CLIENT_HEADERS)
        routes = read_sheet(workbook, "RECORRIDOS", ROUTE_HEADERS)
        validate_clients(clients)
        validate_routes(routes, clients)
        Result.new(clients: clients, routes: routes, errors: @errors)
      end
    ensure
      @io.rewind if @io.respond_to?(:rewind)
    end

    private

    def read_sheet(workbook, name, headers)
      unless workbook.sheets.include?(name)
        error(name, 1, "Hoja", nil, "Falta la hoja #{name}.")
        return []
      end
      sheet = workbook.sheet(name)
      actual = sheet.row(1).map { |value| value.to_s.strip }
      if actual != headers
        [ actual.size, headers.size ].max.times do |index|
          next if actual[index] == headers[index]

          error(name, 1, headers[index] || "Columna #{index + 1}", actual[index], "Encabezado incorrecto o fuera de orden.")
        end
        return []
      end
      return [] if sheet.last_row.nil? || sheet.last_row < 2

      (2..sheet.last_row).filter_map do |number|
        values = headers.each_index.map do |index|
          value = sheet.cell(number, index + 1)
          index.zero? && value.present? ? sheet.formatted_value(number, index + 1).to_s : value
        end
        next if values.all?(&:blank?)

        { row_number: number, data: headers.zip(values).to_h, routes: [] }
      end
    end

    def validate_clients(clients)
      codes = Hash.new { |hash, key| hash[key] = [] }
      clients.each do |row|
        data = row[:data]
        %w[Código\ cliente Nombre Calle Localidad].each { |field| require_value(row, "CLIENTES", field) }
        code = text(data["Código cliente"])
        data["Código cliente"] = code
        codes[code] << row if code
        [ "Bidones habituales 20 L", "Bidones habituales 12 L", "Envases iniciales 20 L", "Envases iniciales 12 L" ].each do |field|
          data[field] = integer(row, "CLIENTES", field, minimum: 0)
        end
        { "Deuda inicial" => :water_opening_debt, "Saldo a favor inicial" => :water_opening_credit }.each do |field, key|
          raw = data[field]
          amounts, invalid = WaterOpeningAmounts.parse({ key => raw }, enabled: true)
          error("CLIENTES", row[:row_number], field, raw, invalid) if invalid
          data[field] = amounts[key]
        end
        if data["Deuda inicial"].to_d.positive? && data["Saldo a favor inicial"].to_d.positive?
          error("CLIENTES", row[:row_number], "Saldo a favor inicial", data["Saldo a favor inicial"], "No puede haber deuda y saldo a favor positivos a la vez.")
        end
      end
      codes.each_value do |duplicates|
        next if duplicates.one?
        duplicates.each { |row| error("CLIENTES", row[:row_number], "Código cliente", row[:data]["Código cliente"], "Código duplicado.") }
      end
    end

    def validate_routes(routes, clients)
      by_code = clients.group_by { |row| row[:data]["Código cliente"] }
      seen_routes = {}
      seen_orders = {}
      routes.each do |row|
        data = row[:data]
        [ "Código cliente", "Repartidor", "Día de entrega", "Frecuencia" ].each { |field| require_value(row, "RECORRIDOS", field) }
        code = text(data["Código cliente"])
        data["Código cliente"] = code
        matches = by_code[code] || []
        if code && !matches.one?
          error("RECORRIDOS", row[:row_number], "Código cliente", code, matches.empty? ? "El código no existe en CLIENTES." : "El código es ambiguo en CLIENTES.")
        elsif code
          matches.first[:routes] << row
        end
        weekday = WEEKDAYS[Locality.normalize_text(data["Día de entrega"])]
        error("RECORRIDOS", row[:row_number], "Día de entrega", data["Día de entrega"], "Indicá un único día válido.") if data["Día de entrega"].present? && !weekday
        frequency = Locality.normalize_text(data["Frecuencia"])
        if data["Frecuencia"].present? && !%w[semanal quincenal].include?(frequency)
          error("RECORRIDOS", row[:row_number], "Frecuencia", data["Frecuencia"], "Usá Semanal o Quincenal.")
        end
        date = date_value(row)
        if frequency == "quincenal" && data["Fecha de próxima visita"].blank?
          error("RECORRIDOS", row[:row_number], "Fecha de próxima visita", nil, "La frecuencia quincenal requiere fecha.")
        end
        if date && weekday && date.cwday != weekday
          error("RECORRIDOS", row[:row_number], "Fecha de próxima visita", data["Fecha de próxima visita"], "La fecha no coincide con el día de entrega.")
        end
        data["Fecha de próxima visita"] = date
        order = integer(row, "RECORRIDOS", "Orden habitual", minimum: 1)
        data["Orden habitual"] = order
        validate_window(row)
        duplicate(row, seen_routes, [ code, weekday ], "Día de entrega", "Recorrido duplicado para el cliente y día.") if code && weekday
        driver = Locality.normalize_text(data["Repartidor"])
        if driver.present? && weekday && order
          key = [ driver, weekday, order ]
          previous = (seen_orders[key] ||= [])
          conflict = previous.find do |other|
            Imports::RecurrenceOverlap.possible?(
              interval_a: frequency == "quincenal" ? 2 : 1, start_a: date,
              interval_b: other[:interval], start_b: other[:date]
            )
          end
          error("RECORRIDOS", row[:row_number], "Orden habitual", order, "Orden repetido en la misma jornada. Revisá también la fila #{conflict[:row]}.") if conflict
          previous << { interval: frequency == "quincenal" ? 2 : 1, date: date, row: row[:row_number] }
        end
      end
    end

    def duplicate(row, seen, key, field, message)
      if seen.key?(key)
        error("RECORRIDOS", row[:row_number], field, row[:data][field], "#{message} Revisá también la fila #{seen[key]}.")
      else
        seen[key] = row[:row_number]
      end
    end

    def date_value(row)
      raw = row[:data]["Fecha de próxima visita"]
      return nil if raw.blank?
      return raw.to_date if raw.is_a?(Date) || raw.is_a?(Time)
      value = raw.to_s.strip
      format = value.match?(/\A\d{4}-\d{2}-\d{2}\z/) ? "%Y-%m-%d" : ("%d/%m/%Y" if value.match?(/\A\d{2}\/\d{2}\/\d{4}\z/))
      raise Date::Error unless format
      Date.strptime(value, format)
    rescue Date::Error
      error("RECORRIDOS", row[:row_number], "Fecha de próxima visita", raw, "Usá una fecha válida AAAA-MM-DD o DD/MM/AAAA.")
      nil
    end

    def validate_window(row)
      raw = row[:data]["Franja horaria"]
      return if raw.blank?
      value = Locality.normalize_text(raw)
      return if [ "manana", "tarde", "sin horario", "cualquier horario" ].include?(value)
      text = raw.to_s.strip
      time_pattern = /(?:[01]?\d|2[0-3]):[0-5]\d/
      return if text.match?(/\A#{time_pattern}\z/)
      match = text.match(/\A(#{time_pattern})\s*(?:a|-|hasta|–)\s*(#{time_pattern})\z/i)
      return if match && Time.strptime(match[1], "%H:%M") < Time.strptime(match[2], "%H:%M")
      error("RECORRIDOS", row[:row_number], "Franja horaria", raw, "Usá Mañana, Tarde, Sin horario, HH:MM o HH:MM a HH:MM.")
    end

    def integer(row, sheet, field, minimum:)
      raw = row[:data][field]
      return nil if raw.blank?
      value = raw.is_a?(Numeric) && raw.finite? && raw == raw.to_i ? raw.to_i.to_s : raw.to_s.strip
      if value.match?(/\A\d+\z/) && value.to_i.between?(minimum, 2_147_483_647)
        value.to_i
      else
        error(sheet, row[:row_number], field, raw, "Indicá un entero entre #{minimum} y 2147483647.")
        nil
      end
    end

    def require_value(row, sheet, field)
      error(sheet, row[:row_number], field, nil, "El campo es obligatorio.") if row[:data][field].blank?
    end

    def text(value)
      value.to_s.strip.presence
    end

    def error(sheet, row, column, value, message)
      @errors << { sheet: sheet, row: row, column: column, value: value, message: message }
    end
  end
end
