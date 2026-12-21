require "csv"
require "roo"
require "zip"

module Imports
  class ParseDeliveries
    MAX_ROWS = 1_000
    attr_reader :ignored_headers
    HEADER_ALIASES = {
      external_code: %w[codigo_entrega cod_entrega id_entrega entrega_id codigo_externo_entrega codigo_externo_de_entrega],
      customer_code: %w[codigo_cliente cod_cliente id_cliente cliente_id codigo_externo_cliente codigo_externo_del_cliente],
      customer_name: %w[cliente nombre_cliente destinatario],
      remito_number: %w[numero_remito numero_de_remito nro_remito nro_de_remito remito comprobante],
      scheduled_date: %w[fecha_entrega fecha_de_entrega fecha_reparto fecha_programada fecha],
      packages_count: %w[bultos cantidad_bultos cantidad_de_bultos paquetes],
      weight_kg: %w[peso_kg peso],
      amount_to_collect: %w[importe_a_cobrar monto_a_cobrar cobrar importe],
      notes: %w[observaciones notas comentario],
      window_start: %w[ventana_desde horario_desde desde],
      window_end: %w[ventana_hasta horario_hasta hasta]
    }.freeze

    def initialize(io:, filename:)
      @io = io
      @filename = filename.to_s.downcase
    end

    def call
      raise ArgumentError, "Usá un archivo .csv o .xlsx." unless @filename.end_with?(".csv", ".xlsx")
      rows = @filename.end_with?(".csv") ? csv_rows : xlsx_rows
      raise ArgumentError, "La planilla está vacía." if rows.empty?

      original_headers = rows.shift.map(&:to_s)
      headers = original_headers.map { |v| normalize_header(v) }
      mapping = HEADER_ALIASES.to_h { |field, aliases| [ field, headers.index { |h| aliases.include?(h) } ] }.compact
      @ignored_headers = original_headers.each_with_index.filter_map { |name, index| name if name.present? && !mapping.value?(index) }
      required = %i[scheduled_date]
      missing = required.reject { |field| mapping.key?(field) }
      missing << :customer_code unless mapping.key?(:customer_code) || mapping.key?(:customer_name)
      missing << :external_code unless mapping.key?(:external_code) || mapping.key?(:remito_number)
      raise ArgumentError, "Faltan columnas: #{missing.join(', ')}." if missing.any?
      raise ArgumentError, "Revisá encabezados repetidos." if headers.reject(&:blank?).uniq.size != headers.reject(&:blank?).size

      rows.each_with_index.filter_map do |cells, index|
        next if cells.all? { |value| value.to_s.strip.blank? }
        data = mapping.to_h { |field, column| [ field, cell_text(cells[column], field) ] }
        { row_number: index + 2, data: data.transform_keys(&:to_s) }
      end
    ensure
      @io.rewind if @io.respond_to?(:rewind)
    end

    private

    def normalize_header(value)
      Locality.normalize_text(value.to_s).gsub(/[^a-z0-9]+/, "_").gsub(/\A_|_\z/, "")
    end

    def cell_text(value, field)
      case value
      when nil then ""
      when Date then value.iso8601
      when Time, DateTime then field.to_s.start_with?("window_") ? value.strftime("%H:%M") : value.to_date.iso8601
      when Float then value == value.to_i ? value.to_i.to_s : value.to_s
      else value.to_s.strip
      end
    end

    def csv_rows
      raw = @io.read.to_s
      raw = raw.force_encoding("UTF-8")
      raw = raw.force_encoding("ISO-8859-1").encode("UTF-8") unless raw.valid_encoding?
      raw = raw.sub(/\A\xEF\xBB\xBF/, "")
      separator = raw.lines.first.to_s.count(";") > raw.lines.first.to_s.count(",") ? ";" : ","
      rows = []
      CSV.new(raw, col_sep: separator).each do |row|
        rows << row
        raise ArgumentError, "La planilla supera #{MAX_ROWS} filas." if rows.size > MAX_ROWS + 1
      end
      rows
    rescue CSV::MalformedCSVError
      raise ArgumentError, "El CSV tiene filas o comillas inválidas."
    end

    def xlsx_rows
      Zip::File.open(@io.path) do |zip|
        raise ArgumentError, "El XLSX descomprimido supera 25 MB." if zip.entries.sum(&:size) > 25.megabytes
      end
      workbook = Roo::Spreadsheet.open(@io.respond_to?(:path) ? @io.path : @io, extension: :xlsx)
      sheet = workbook.sheet(0)
      return [] unless sheet.first_row
      raise ArgumentError, "La planilla supera #{MAX_ROWS} filas." if sheet.last_row - sheet.first_row > MAX_ROWS
      headers = sheet.row(sheet.first_row)
      code_columns = headers.each_index.select do |index|
        %i[external_code customer_code remito_number].any? do |field|
          HEADER_ALIASES[field].include?(normalize_header(headers[index]))
        end
      end
      (sheet.first_row..sheet.last_row).map do |row_index|
        cells = sheet.row(row_index)
        if row_index > sheet.first_row
          code_columns.each do |column|
            formatted = sheet.formatted_value(row_index, column + 1)
            cells[column] = formatted if formatted.present?
          end
        end
        cells
      end
    rescue ArgumentError
      raise
    rescue StandardError
      raise ArgumentError, "El XLSX no se pudo leer. Revisá que no esté dañado."
    end
  end
end
