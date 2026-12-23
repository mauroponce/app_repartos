require "zlib"

module Imports
  # Contrato aislado de la importación anterior: nunca consulta ni escribe la base.
  class ParseWaterWorkbookV2 < ParseWaterWorkbook
    HEADERS = {
      "CLIENTES" => [ "Código cliente", "Nombre", "Teléfono", "Calle", "Altura", "Localidad", "Detalles del domicilio", "Observaciones", "Deuda inicial", "Saldo a favor inicial" ],
      "PRODUCTOS" => [ "Código producto", "Nombre", "Unidad de venta", "Precio en ARS", "Código tipo de envase", "Envases por unidad de venta", "Activo", "Identidad histórica" ],
      "TIPOS_DE_ENVASE" => [ "Código tipo de envase", "Nombre", "Identidad histórica" ],
      "CONSUMOS_HABITUALES" => [ "Código cliente", "Código producto", "Cantidad habitual", "Precio especial en ARS" ],
      "ENVASES_INICIALES" => [ "Código cliente", "Código tipo de envase", "Cantidad inicial" ],
      "RECORRIDOS" => ROUTE_HEADERS
    }.freeze
    VERSION = "2".freeze
    MAX_FILE_SIZE = 5.megabytes
    MAX_ROWS = 10_000
    MAX_COLUMNS = 32
    MAX_TEXT = 1_000
    MAX_AMOUNT = BigDecimal("9999999999.99")
    Result = Data.define(:clients, :products, :container_types, :usual_consumptions, :opening_containers, :routes, :errors)

    def call
      @errors = []
      @reference_indexes = {}
      @io.rewind if @io.respond_to?(:rewind)
      Tempfile.create([ "agua_v2_", ".xlsx" ], binmode: true) do |file|
        IO.copy_stream(@io, file, MAX_FILE_SIZE + 1)
        raise ArgumentError, "El archivo supera los 5 MB." if file.size > MAX_FILE_SIZE
        file.flush
        inspect_formulas(file.path)
        return result({}) if @errors.any?

        workbook = Roo::Excelx.new(file.path)
        expected = HEADERS.keys + [ "INSTRUCCIONES" ]
        if workbook.sheets != expected
          error("ARCHIVO", 1, "Hojas", workbook.sheets.join(", "), "Las hojas deben coincidir con la plantilla V2 y conservar su orden.")
        end
        if workbook.sheets.include?("INSTRUCCIONES")
          instructions = workbook.sheet("INSTRUCCIONES")
          if valid_size?(instructions, "INSTRUCCIONES")
            validate_cell_lengths(instructions, "INSTRUCCIONES", Array.new(instructions.last_column.to_i) { |i| "Columna #{i + 1}" })
            if instructions.cell(1, 1) != "Versión de la plantilla" || instructions.cell(1, 2).to_s.strip != VERSION
              error("INSTRUCCIONES", 1, "Versión", instructions.cell(1, 2), "La versión debe ser 2.")
            end
          end
        end
        rows = HEADERS.to_h { |name, headers| [ name, read_v2_sheet(workbook, name, headers) ] }
        validate_v2(rows)
        result(rows)
      end
    rescue StandardError => e
      raise unless e.is_a?(ArgumentError) || e.is_a?(Zip::Error) || e.is_a?(Zlib::Error) || e.is_a?(IOError) || e.is_a?(Nokogiri::XML::SyntaxError) || e.is_a?(TypeError)
      error("ARCHIVO", 1, "Archivo", nil, "No se pudo leer el XLSX: #{e.message}")
      result({})
    ensure
      @io.rewind if @io.respond_to?(:rewind)
    end

    private

    def result(rows)
      Result.new(clients: rows.fetch("CLIENTES", []), products: rows.fetch("PRODUCTOS", []),
        container_types: rows.fetch("TIPOS_DE_ENVASE", []), usual_consumptions: rows.fetch("CONSUMOS_HABITUALES", []),
        opening_containers: rows.fetch("ENVASES_INICIALES", []), routes: rows.fetch("RECORRIDOS", []), errors: @errors)
    end

    def inspect_formulas(path)
      WaterWorkbookXml.new(path: path).each_formula do |name, row, letters, formula|
        index = letters.chars.reduce(0) { |number, letter| number * 26 + letter.ord - 64 } - 1
        column = HEADERS.fetch(name, [])[index] || "Columna #{letters}"
        error(name, row, column, "=#{formula}", "No se admiten fórmulas; cargá un valor explícito.")
      end
    end

    def read_v2_sheet(workbook, name, headers)
      return read_sheet(workbook, name, headers) unless workbook.sheets.include?(name)
      sheet = workbook.sheet(name)
      return [] unless valid_size?(sheet, name)
      if sheet.last_column.to_i > headers.size
        error(name, 1, "Columnas", sheet.last_column, "La hoja contiene columnas adicionales.")
      end
      validate_cell_lengths(sheet, name, headers)
      rows = read_sheet(workbook, name, headers)
      rows.each do |row|
        headers.each_with_index do |field, index|
          raw = sheet.cell(row[:row_number], index + 1)
          row[:data][field] = nil if raw.is_a?(String) && raw.strip.empty?
          if raw == true || raw == false
            unless name == "PRODUCTOS" && field == "Activo"
              error(name, row[:row_number], field, raw, "No se admite un valor booleano en este campo.")
              row[:data][field] = nil
            end
            next
          end
          next unless field.start_with?("Código ") && raw.present?
          unless raw.is_a?(String)
            error(name, row[:row_number], field, raw, "Cargá el código como texto para conservar sus ceros iniciales.")
            row[:data][field] = nil
          else
            row[:data][field] = text(raw)
          end
        end
      end
      rows
    end

    # El parser V1 usa blank?, que considera false una celda vacía.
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
        values = headers.each_index.map { |index| sheet.cell(number, index + 1) }
        next if values.all? { |value| value.nil? || (value.is_a?(String) && value.strip.empty?) }

        { row_number: number, data: headers.zip(values).to_h, routes: [] }
      end
    end

    def valid_size?(sheet, name)
      return true if sheet.last_row.to_i <= MAX_ROWS + 1 && sheet.last_column.to_i <= MAX_COLUMNS

      error(name, 1, "Tamaño", nil, "La hoja supera 10000 filas de datos o 32 columnas.")
      false
    end

    def validate_cell_lengths(sheet, name, headers)
      return if sheet.last_row.nil?

      (1..sheet.last_row).each do |number|
        headers.each_with_index do |field, index|
          raw = sheet.cell(number, index + 1)
          error(name, number, field, raw, "El valor supera los 1000 caracteres.") if raw.to_s.length > MAX_TEXT
        end
      end
    end

    def validate_v2(rows)
      clients, products, containers, consumptions, balances, routes = HEADERS.keys.map { |key| rows[key] }
      validate_v2_clients(clients)
      validate_containers(containers)
      validate_products(products, containers)
      validate_consumptions(consumptions, clients, products)
      validate_balances(balances, clients, containers)
      validate_routes(routes, clients)
    end

    def validate_v2_clients(rows)
      rows.each do |row|
        require_value(row, "CLIENTES", "Código cliente")
        [ "Deuda inicial", "Saldo a favor inicial" ].each { |field| amount(row, "CLIENTES", field) }
        data = row[:data]
        if data["Deuda inicial"].to_d.positive? && data["Saldo a favor inicial"].to_d.positive?
          error("CLIENTES", row[:row_number], "Saldo a favor inicial", data["Saldo a favor inicial"], "No puede haber deuda y saldo a favor positivos a la vez.")
        end
      end
      unique(rows, "CLIENTES", "Código cliente")
    end

    def validate_containers(rows)
      rows.each do |row|
        require_value(row, "TIPOS_DE_ENVASE", "Código tipo de envase")
        historical(row, "TIPOS_DE_ENVASE")
      end
      unique(rows, "TIPOS_DE_ENVASE", "Código tipo de envase")
      unique(rows, "TIPOS_DE_ENVASE", "Identidad histórica")
    end

    def validate_products(rows, containers)
      rows.each do |row|
        sheet = "PRODUCTOS"
        data = row[:data]
        require_value(row, sheet, "Código producto")
        data["Unidad de venta"] = text(data["Unidad de venta"])
        if data["Unidad de venta"] && !Product::SALE_UNITS.include?(data["Unidad de venta"])
          error(sheet, row[:row_number], "Unidad de venta", data["Unidad de venta"], "Usá unit, pack o crate.")
        end
        historical(row, sheet)
        amount(row, sheet, "Precio en ARS")
        raw_active = data["Activo"]
        if raw_active == true || raw_active == false
          data["Activo"] = raw_active
        else
          active = Locality.normalize_text(raw_active)
          if raw_active.present? && !%w[si no].include?(active)
            error(sheet, row[:row_number], "Activo", raw_active, "Usá Sí o No.")
          end
          data["Activo"] = { "si" => true, "no" => false }[active]
        end
        container = reference(row, sheet, "Código tipo de envase", containers, "TIPOS_DE_ENVASE", required: false)
        raw_count = data["Envases por unidad de venta"]
        data["Envases por unidad de venta"] = integer(row, sheet, "Envases por unidad de venta", minimum: 1)
        next if data["Identidad histórica"].blank?
        incompatible_unit = data["Unidad de venta"].present? && data["Unidad de venta"] != "unit"
        incompatible_count = raw_count.present? && data["Envases por unidad de venta"] != 1
        container_key = container&.dig(:data, "Identidad histórica")
        incompatible_container = container_key.present? && container_key != data["Identidad histórica"]
        if incompatible_unit || incompatible_count || incompatible_container
          error(sheet, row[:row_number], "Identidad histórica", data["Identidad histórica"], "El producto histórico requiere unidad, un envase y un tipo con la misma identidad histórica.")
        end
      end
      unique(rows, "PRODUCTOS", "Código producto")
      unique(rows, "PRODUCTOS", "Identidad histórica")
    end

    def validate_consumptions(rows, clients, products)
      seen = {}
      rows.each do |row|
        sheet = "CONSUMOS_HABITUALES"
        reference(row, sheet, "Código cliente", clients, "CLIENTES")
        reference(row, sheet, "Código producto", products, "PRODUCTOS")
        row[:data]["Cantidad habitual"] = integer(row, sheet, "Cantidad habitual", minimum: 0)
        amount(row, sheet, "Precio especial en ARS")
        unique_pair(row, sheet, seen, "Código cliente", "Código producto")
      end
    end

    def validate_balances(rows, clients, containers)
      seen = {}
      rows.each do |row|
        sheet = "ENVASES_INICIALES"
        reference(row, sheet, "Código cliente", clients, "CLIENTES")
        reference(row, sheet, "Código tipo de envase", containers, "TIPOS_DE_ENVASE")
        row[:data]["Cantidad inicial"] = integer(row, sheet, "Cantidad inicial", minimum: 0)
        unique_pair(row, sheet, seen, "Código cliente", "Código tipo de envase")
      end
    end

    def validate_routes(routes, clients)
      clients_by_code = clients.group_by { |row| row[:data]["Código cliente"] }
      seen_routes = {}
      seen_orders = Hash.new { |hash, key| hash[key] = [] }
      routes.each do |row|
        sheet = "RECORRIDOS"
        data = row[:data]
        [ "Código cliente", "Día de entrega" ].each { |field| require_value(row, sheet, field) }
        code = text(data["Código cliente"])
        data["Código cliente"] = code
        matches = clients_by_code[code] || []
        if code && !matches.one?
          error(sheet, row[:row_number], "Código cliente", code, matches.empty? ? "El código no existe en CLIENTES." : "El código es ambiguo en CLIENTES.")
        elsif code
          matches.first[:routes] << row
        end
        raw_day = data["Día de entrega"]
        weekday = WEEKDAYS[Locality.normalize_text(raw_day)]
        error(sheet, row[:row_number], "Día de entrega", raw_day, "Indicá un único día válido.") if raw_day.present? && !weekday
        raw_frequency = data["Frecuencia"]
        frequency = Locality.normalize_text(raw_frequency)
        if raw_frequency.present? && !%w[semanal quincenal].include?(frequency)
          error(sheet, row[:row_number], "Frecuencia", raw_frequency, "Usá Semanal o Quincenal.")
        end
        date = date_value(row)
        if date && weekday && date.cwday != weekday
          error(sheet, row[:row_number], "Fecha de próxima visita", data["Fecha de próxima visita"], "La fecha no coincide con el día de entrega.")
        end
        data["Fecha de próxima visita"] = date
        order = integer(row, sheet, "Orden habitual", minimum: 1)
        data["Orden habitual"] = order
        validate_window(row)
        duplicate(row, seen_routes, [ code, weekday ], "Día de entrega", "Recorrido duplicado para el cliente y día.") if code && weekday
        driver = Locality.normalize_text(data["Repartidor"])
        next if driver.blank? || weekday.nil? || order.nil? || !%w[semanal quincenal].include?(frequency)
        next if frequency == "quincenal" && date.nil?

        interval = frequency == "quincenal" ? 2 : 1
        key = [ driver, weekday, order ]
        conflict = seen_orders[key].find do |other|
          RecurrenceOverlap.possible?(interval_a: interval, start_a: date, interval_b: other[:interval], start_b: other[:date])
        end
        error(sheet, row[:row_number], "Orden habitual", order, "Orden repetido en la misma jornada. Revisá también la fila #{conflict[:row]}.") if conflict
        seen_orders[key] << { interval: interval, date: date, row: row[:row_number] }
      end
    end

    def historical(row, sheet)
      value = text(row[:data]["Identidad histórica"])
      row[:data]["Identidad histórica"] = value
      if value && !Product::HISTORICAL_KEYS.include?(value)
        error(sheet, row[:row_number], "Identidad histórica", value, "Usá water_20l o water_12l, o dejá el campo vacío.")
      end
    end

    def amount(row, sheet, field)
      raw = row[:data][field]
      amounts, invalid = WaterOpeningAmounts.parse({ water_opening_debt: raw }, enabled: true)
      value = amounts[:water_opening_debt]
      invalid ||= "El importe supera el máximo admitido." if value && value > MAX_AMOUNT
      error(sheet, row[:row_number], field, raw, invalid) if invalid
      row[:data][field] = invalid ? nil : value
    end

    def reference(row, sheet, field, target, target_name, required: true)
      require_value(row, sheet, field) if required
      code = row[:data][field]
      return if code.blank?
      index = (@reference_indexes[[ target.object_id, field ]] ||= target.group_by { |item| item[:data][field] })
      matches = index.fetch(code, [])
      unless matches.one?
        error(sheet, row[:row_number], field, code, matches.empty? ? "El código no existe en #{target_name}." : "El código es ambiguo en #{target_name}.")
      end
      matches.one? ? matches.first : nil
    end

    def unique(rows, sheet, field)
      rows.group_by { |row| row[:data][field] }.each do |value, matches|
        next if value.blank? || matches.one?
        matches.each { |row| error(sheet, row[:row_number], field, value, "Valor duplicado.") }
      end
    end

    def unique_pair(row, sheet, seen, first, second)
      key = row[:data].values_at(first, second)
      return if key.any?(&:blank?)
      if seen.key?(key)
        error(sheet, row[:row_number], second, key.last, "Combinación duplicada; revisá también la fila #{seen[key]}.")
      else
        seen[key] = row[:row_number]
      end
    end
  end
end
