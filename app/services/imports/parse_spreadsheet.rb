require "csv"
require "zip"
require "rexml/document"

module Imports
  class ParseSpreadsheet
    HEADER_ALIASES = {
      name: %w[nombre cliente razon_social comercio destinatario name customer],
      code: %w[codigo code id_cliente cod_cliente numero_cliente],
      phone: %w[telefono tel celular whatsapp phone],
      street: %w[calle direccion domicilio dir address street],
      street_number: %w[altura numero nro num street_number],
      address_details: %w[piso depto departamento detalle piso_depto entre_calles observaciones_direccion],
      locality: %w[localidad ciudad barrio partido city locality],
      notes: %w[notas observaciones comentarios notes]
    }.freeze

    def initialize(io:, filename:)
      @io = io
      @filename = filename.to_s.downcase
    end

    def call
      raw_rows = if @filename.end_with?(".xlsx")
        parse_xlsx(@io)
      else
        parse_csv(@io)
      end

      return [] if raw_rows.size < 2

      headers = raw_rows.first.map { |h| normalize_header(h) }
      mapping = detect_mapping(headers)

      raw_rows.drop(1).each_with_index.filter_map do |cells, idx|
        next if cells.all? { |c| c.to_s.strip.blank? }

        raw_hash = {}
        headers.each_with_index do |h, col_idx|
          key = h.presence || "col_#{col_idx + 1}"
          raw_hash[key] = cells[col_idx].to_s.strip
        end

        {
          row_number: idx + 2,
          raw_data: raw_hash,
          extracted: extract_fields(cells, mapping)
        }
      end
    end

    private

    def normalize_header(text)
      Locality.normalize_text(text.to_s).tr(" ", "_")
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

      # Si street incluye altura al final (ej: "Av. Maipú 380") y no vino street_number separado
      if result[:street].present? && result[:street_number].blank?
        if (m = result[:street].match(/\A(.+?)\s+(\d{1,6})\s*\z/))
          result[:street] = m[1].strip
          result[:street_number] = m[2].strip
        end
      end

      result
    end

    def parse_csv(io)
      content = io.read
      content = content.force_encoding("UTF-8")
      unless content.valid_encoding?
        content = content.force_encoding("ISO-8859-1").encode("UTF-8", invalid: :replace, undef: :replace)
      end
      content = content.sub(/\A\xEF\xBB\xBF/, "")

      first_line = content.lines.first.to_s
      col_sep = first_line.count(";") > first_line.count(",") ? ";" : ","
      CSV.parse(content, col_sep: col_sep, liberal_parsing: true)
    end

    def parse_xlsx(io)
      rows = []
      Zip::File.open_buffer(io) do |zip|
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
              raw_val = value_el.text.to_s
              if (cell_type.nil? || cell_type == "n") && raw_val.match?(/\A-?\d+\.0+\z/)
                raw_val.sub(/\.0+\z/, "")
              else
                raw_val
              end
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
