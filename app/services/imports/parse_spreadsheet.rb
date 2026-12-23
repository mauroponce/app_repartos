require "csv"
require "roo"
require "tempfile"
require "zip"
require "rexml/document"

module Imports
  class ParseSpreadsheet
    HEADER_ALIASES = {
      name: %w[nombre cliente razon_social nombre_razon_social comercio destinatario name customer],
      external_code: %w[codigo codigo_cliente cod_cliente id_cliente numero_cliente customer_code external_code],
      phone: %w[telefono tel celular whatsapp phone],
      street: %w[calle direccion domicilio dir address street],
      street_number: %w[altura numero nro num street_number],
      address_details: %w[piso depto departamento detalle piso_depto entre_calles entre_calles_piso_depto referencia observaciones_direccion],
      locality: %w[localidad ciudad barrio partido city locality],
      notes: %w[notas observaciones comentarios notes],
      usual_driver: %w[repartidor repartidor_habitual chofer chofer_habitual driver],
      weekdays: %w[dias dias_de_entrega dias_visita dias_de_visita dias_reparto],
      frequency: %w[frecuencia periodicidad recurrencia frequency],
      next_visit: %w[fecha_de_proxima_visita fecha_proxima_visita proxima_visita next_visit],
      time_window: %w[franja_horaria horario ventana_horaria franja hora_entrega],
      packages_count: %w[bultos bultos_habituales cantidad_bultos paquetes],
      water_initial_20l: %w[saldo_inicial_20l envases_iniciales_20l saldo_bidones_20l],
      water_initial_12l: %w[saldo_inicial_12l envases_iniciales_12l saldo_bidones_12l],
      water_usual_20l: %w[bidones_habituales_20l bidones_habituales_20_l consumo_20 consumo_20l consumo_20_l cantidad_20 cantidad_20l cantidad_20_l habituales_20l],
      water_usual_12l: %w[bidones_habituales_12l bidones_habituales_12_l consumo_12 consumo_12l consumo_12_l cantidad_12 cantidad_12l cantidad_12_l habituales_12l],
      water_opening_debt: %w[deuda_inicial deuda saldo_deudor saldo_inicial_deuda],
      water_opening_credit: %w[credito_inicial saldo_a_favor saldo_favor saldo_inicial_a_favor]
    }.freeze

    def initialize(io:, filename:)
      @io = io
      @filename = filename.to_s
    end

    def call
      raw_rows = if @filename.downcase.end_with?(".xlsx")
        parse_xlsx_with_roo(@io)
      else
        parse_csv(@io)
      end

      return [] if raw_rows.size < 2

      header_cells = raw_rows.first
      original_headers = header_cells.each_with_index.map do |h, idx|
        h.to_s.strip.presence || "col_#{idx + 1}"
      end
      normalized_headers = header_cells.map { |h| normalize_header(h) }
      mapping = detect_mapping(normalized_headers)

      raw_rows.drop(1).each_with_index.filter_map do |cells, idx|
        formatted_cells = Array(cells).map { |c| format_cell(c) }
        next if formatted_cells.all?(&:blank?)

        raw_hash = {}
        original_headers.each_with_index do |orig_key, col_idx|
          raw_hash[orig_key] = formatted_cells[col_idx].to_s
        end

        {
          row_number: idx + 2,
          raw_data: raw_hash,
          extracted: extract_fields(formatted_cells, mapping)
        }
      end
    end

    private

    def format_cell(value)
      case value
      when nil
        ""
      when Float
        value == value.to_i ? value.to_i.to_s : value.to_s.strip
      when Integer
        value.to_s
      else
        str = value.to_s.strip
        str.match?(/\A-?\d+\.0+\z/) ? str.sub(/\.0+\z/, "") : str
      end
    end

    def normalize_header(text)
      Locality.normalize_text(text.to_s).gsub(/[^a-z0-9]+/, "_").gsub(/\A_|_\z/, "")
    end

    def detect_mapping(headers)
      mapping = {}
      HEADER_ALIASES.each do |field, aliases|
        idx = headers.index { |h| aliases.include?(h) }
        mapping[field] = idx if idx
      end
      mapping
    end

    def extract_fields(cells, mapping)
      result = {}
      mapping.each do |field, idx|
        result[field] = cells[idx].to_s.strip.presence
      end

      result[:street_number] = nil if result[:street_number].to_s.match?(/\As\/n\z/i)

      # Si street incluye "s/n" al final (ej: "Calle Falsa s/n")
      if result[:street].present? && result[:street_number].blank? && !mapping.key?(:street_number)
        if (sn = result[:street].match(/\A(.+?)\s+s\/n\s*\z/i))
          result[:street] = sn[1].strip
        elsif (m = result[:street].match(/\A(.+?)\s+(\d{1,6})\s*\z/))
          # Si street incluye altura al final (ej: "Av. Maipú 380") y no vino street_number separado
          result[:street] = m[1].strip
          result[:street_number] = m[2].strip
        end
      end

      result
    end

    def parse_xlsx_with_roo(io)
      with_xlsx_path(io) do |path|
        workbook = Roo::Spreadsheet.open(path, extension: :xlsx)
        if workbook.sheets.any? { |name| Locality.normalize_text(name) == "recorridos" }
          raise ArgumentError, "Todavía no se pueden importar archivos con hoja Recorridos."
        end
        sheet = workbook.sheet(0)
        first = sheet.first_row
        last = sheet.last_row
        return [] if first.nil? || last.nil? || last < first

        code_column = sheet.row(first).index do |header|
          HEADER_ALIASES[:external_code].include?(normalize_header(header))
        end
        (first..last).map do |row_idx|
          values = sheet.row(row_idx)
          if row_idx > first && code_column
            formatted_code = sheet.formatted_value(row_idx, code_column + 1)
            values[code_column] = formatted_code if formatted_code.present?
          end
          values
        end
      end
    rescue Roo::FileNotFound
      io.rewind if io.respond_to?(:rewind)
      parse_xlsx_xml_fallback(io)
    ensure
      io.rewind if io.respond_to?(:rewind)
    end

    def with_xlsx_path(io)
      if io.respond_to?(:path) && io.path.present? && File.exist?(io.path)
        yield io.path
      else
        io.rewind if io.respond_to?(:rewind)
        Tempfile.create([ "customer_import_", ".xlsx" ], binmode: true) do |tmp|
          tmp.write(io.read)
          tmp.flush
          yield tmp.path
        end
      end
    end

    def parse_csv(io)
      io.rewind if io.respond_to?(:rewind)
      content = io.read
      content = content.force_encoding("UTF-8")
      unless content.valid_encoding?
        content = content.force_encoding("ISO-8859-1").encode("UTF-8", invalid: :replace, undef: :replace)
      end
      content = content.sub(/\A\xEF\xBB\xBF/, "")

      first_line = content.lines.first.to_s
      col_sep = first_line.count(";") > first_line.count(",") ? ";" : ","
      CSV.parse(content, col_sep: col_sep, liberal_parsing: true)
    ensure
      io.rewind if io.respond_to?(:rewind)
    end

    def parse_xlsx_xml_fallback(io)
      rows = []
      Zip::File.open_buffer(io) do |zip|
        workbook_entry = zip.find_entry("xl/workbook.xml")
        if workbook_entry
          doc = REXML::Document.new(workbook_entry.get_input_stream.read)
          if doc.elements.to_a("//sheets/sheet").any? { |sheet| Locality.normalize_text(sheet.attributes["name"]) == "recorridos" }
            raise ArgumentError, "Todavía no se pueden importar archivos con hoja Recorridos."
          end
        end
        shared_strings = extract_shared_strings(zip)
        sheet_entry = first_worksheet_entry(zip)
        return [] unless sheet_entry

        doc = REXML::Document.new(sheet_entry.get_input_stream.read)
        doc.elements.each("worksheet/sheetData/row") do |row_el|
          row_cells = []
          row_el.elements.each("c") do |cell_el|
            ref = cell_el.attributes["r"].to_s
            col_index = column_ref_to_index(ref)
            row_cells << "" while row_cells.size < col_index

            cell_type = cell_el.attributes["t"]
            value_el = cell_el.elements["v"]
            inline_el = cell_el.elements["is/t"]

            val = if cell_type == "s" && value_el
              shared_strings[value_el.text.to_i].to_s
            elsif cell_type == "inlineStr" && inline_el
              inline_el.text.to_s
            elsif value_el
              value_el.text.to_s
            else
              ""
            end
            row_cells[col_index] = val
          end
          rows << row_cells
        end
      end
      rows
    end

    def first_worksheet_entry(zip)
      target = discover_first_worksheet_path(zip)
      (target && zip.find_entry(target)) || zip.find_entry("xl/worksheets/sheet1.xml")
    end

    def discover_first_worksheet_path(zip)
      workbook_entry = zip.find_entry("xl/workbook.xml")
      rels_entry = zip.find_entry("xl/_rels/workbook.xml.rels")
      return nil unless workbook_entry && rels_entry

      workbook_doc = REXML::Document.new(workbook_entry.get_input_stream.read)
      first_sheet = workbook_doc.elements["workbook/sheets/sheet"] || workbook_doc.elements["//sheets/sheet"]
      return nil unless first_sheet

      rid = first_sheet.attributes["r:id"] || first_sheet.attributes["id"]
      return nil if rid.blank?

      rels_doc = REXML::Document.new(rels_entry.get_input_stream.read)
      rel = rels_doc.elements.to_a("Relationships/Relationship").find { |el| el.attributes["Id"] == rid }
      return nil unless rel

      target = rel.attributes["Target"].to_s.sub(%r{\A/+}, "")
      return nil if target.blank?

      target.start_with?("xl/") ? target : "xl/#{target}"
    rescue REXML::ParseException
      nil
    end

    def extract_shared_strings(zip)
      entry = zip.find_entry("xl/sharedStrings.xml")
      return [] unless entry

      doc = REXML::Document.new(entry.get_input_stream.read)
      strings = []
      doc.elements.each("sst/si") do |si|
        text = +""
        si.elements.each(".//t") { |t| text << t.text.to_s }
        strings << text
      end
      strings
    end

    def column_ref_to_index(ref)
      letters = ref.gsub(/\d+/, "")
      return 0 if letters.blank?
      letters.each_char.reduce(0) { |acc, ch| (acc * 26) + (ch.ord - "A".ord + 1) } - 1
    end
  end
end
