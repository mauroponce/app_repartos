require "pathname"
require "zip"

module Imports
  # Inspecciona las celdas reales del archivo, incluso las que Roo omite.
  class WaterWorkbookXml
    MAX_FILE_SIZE = 50.megabytes
    MAX_COMPONENTS = 1_000
    WORKBOOK = "xl/workbook.xml".freeze
    RELATIONSHIPS = "xl/_rels/workbook.xml.rels".freeze
    RELATIONSHIP_NAMESPACES = %w[
      http://schemas.openxmlformats.org/officeDocument/2006/relationships
      http://purl.oclc.org/ooxml/officeDocument/relationships
    ].freeze

    def initialize(path:)
      @path = path
    end

    def each_formula
      Zip::File.open(@path) do |zip|
        raise ArgumentError, "El archivo contiene demasiados componentes." if zip.entries.size > MAX_COMPONENTS
        raise ArgumentError, "El archivo descomprimido supera los 50 MB." if zip.sum(&:size) > MAX_FILE_SIZE
        raise ArgumentError, "El archivo contiene componentes duplicados." if zip.entries.map(&:name).uniq.size != zip.entries.size

        # Roo también procesa estilos y cadenas compartidas: validamos todos los XML
        # con NONET y sin declaraciones de entidades antes de entregarle el archivo.
        zip.entries.each do |entry|
          read_xml(zip, entry.name) if entry.name.end_with?(".xml", ".rels")
        end
        workbook = read_xml(zip, WORKBOOK)
        relationships = read_xml(zip, RELATIONSHIPS)
        targets = worksheet_targets(relationships)
        seen = Set.new
        workbook.xpath("//*[local-name()='sheets']/*[local-name()='sheet']").each do |sheet|
          name = sheet["name"].to_s
          id = sheet.attribute_nodes.find { |attr| attr.name == "id" && RELATIONSHIP_NAMESPACES.include?(attr.namespace&.href) }&.value
          path = targets[id]
          raise ArgumentError, "Hay una relación de hoja inválida o duplicada." if name.blank? || path.nil? || !seen.add?(path)

          inspect_sheet(read_xml(zip, path), name) { |*args| yield(*args) }
        end
      end
    end

    private

    def read_xml(zip, name)
      entry = zip.find_entry(name)
      raise ArgumentError, "Falta un componente del XLSX: #{name}." unless entry
      raise ArgumentError, "Un componente supera los 50 MB." if entry.size > MAX_FILE_SIZE

      contents = entry.get_input_stream { |stream| stream.read(MAX_FILE_SIZE + 1) }
      raise ArgumentError, "Un componente supera los 50 MB." if contents.bytesize > MAX_FILE_SIZE
      document = Nokogiri::XML(contents) { |config| config.strict.nonet }
      raise ArgumentError, "No se admiten declaraciones de entidades XML." if document.internal_subset || document.external_subset
      document
    end

    def worksheet_targets(relationships)
      targets = {}
      relationships.xpath("//*[local-name()='Relationship']").each do |relationship|
        next unless relationship["Type"].to_s.end_with?("/worksheet")
        id = relationship["Id"]
        target = relationship["Target"].to_s
        if id.blank? || targets.key?(id) || relationship["TargetMode"].to_s.casecmp?("External") || target.include?("%") || target.include?("\\")
          raise ArgumentError, "Hay una relación de hoja inválida."
        end
        path = target.start_with?("/") ? target.delete_prefix("/") : File.join("xl", target)
        path = Pathname.new(path).cleanpath.to_s
        raise ArgumentError, "La ruta de una hoja es inválida." unless path.start_with?("xl/") && path.end_with?(".xml")
        targets[id] = path
      end
      targets
    end

    def inspect_sheet(document, name)
      document.xpath("//*[local-name()='c']/*[local-name()='f']").each do |formula|
        reference = formula.parent["r"].to_s
        match = /\A([A-Z]{1,3})([1-9][0-9]*)\z/.match(reference)
        raise ArgumentError, "Una fórmula tiene una referencia de celda inválida." unless match

        yield name, match[2].to_i, match[1], formula.text
      end
    end
  end
end
