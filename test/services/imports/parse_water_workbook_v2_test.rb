require "test_helper"
require "cgi"
require "tempfile"
require "zip"

class Imports::ParseWaterWorkbookV2Test < ActiveSupport::TestCase
  TEMPLATE = Rails.root.join("app/assets/templates/plantilla_importacion_agua_v2.xlsx")
  FIXTURE = Rails.root.join("test/fixtures/files/agua_v2_300.xlsx")
  HEADERS = Imports::ParseWaterWorkbookV2::HEADERS

  test "la plantilla vacía tiene las siete hojas y el contrato exacto" do
    workbook = Roo::Excelx.new(TEMPLATE.to_s)
    assert_equal HEADERS.keys + [ "INSTRUCCIONES" ], workbook.sheets
    HEADERS.each do |name, headers|
      assert_equal headers, workbook.sheet(name).row(1)
      assert_nil workbook.sheet(name).cell(2, 1)
    end
    instructions = workbook.sheet("INSTRUCCIONES")
    descriptions = (1..instructions.last_row).map { |row| instructions.cell(row, 2).to_s }.join(" ")
    assert_includes descriptions, "Ambos campos vacíos conservan configuración existente"
    assert_includes descriptions, "No se admiten fórmulas"
    assert_includes descriptions, "Vacío: no proporcionado"
    assert_empty parse(TEMPLATE).errors
  end

  test "procesa 300 clientes sin escrituras y preserva ceros y desconocidos" do
    writes = []
    subscriber = ActiveSupport::Notifications.subscribe("sql.active_record") do |*, payload|
      sql = payload[:sql]
      writes << sql if sql.match?(/\A\s*(INSERT|UPDATE|DELETE|TRUNCATE)\b/i) ||
        (sql.match?(/\A\s*SELECT\b/i) && sql.match?(/\b(customers|products|returnable_container_types|customer_products|customer_container_balances|customer_schedules|companies)\b/i))
    end
    result = parse(FIXTURE)
    assert_empty writes
    assert_empty result.errors
    assert_equal 300, result.clients.size
    assert_equal 300, result.routes.size
    assert_equal 6, result.products.size
    assert_equal "00001", result.clients.first[:data]["Código cliente"]
    assert_equal BigDecimal("1500"), result.products[2][:data]["Precio en ARS"]
    assert_equal BigDecimal("1200"), result.usual_consumptions.first[:data]["Precio especial en ARS"]
    assert_nil result.usual_consumptions.first[:data]["Cantidad habitual"]
    assert_equal 0, result.usual_consumptions.second[:data]["Cantidad habitual"]
    assert_nil result.opening_containers.first[:data]["Cantidad inicial"]
    assert_equal 0, result.opening_containers.second[:data]["Cantidad inicial"]
    assert_nil result.clients.first[:data]["Saldo a favor inicial"]
    assert_equal 0, result.clients.first[:data]["Deuda inicial"]
  ensure
    ActiveSupport::Notifications.unsubscribe(subscriber) if subscriber
  end

  test "detecta duplicados, referencias, montos, identidades y configuraciones inválidas" do
    sheets = {
      "CLIENTES" => [ [ "001", "Uno", nil, "Calle", nil, "Banfield", nil, nil, "1.234", nil ], [ "001", "Dos", nil, "Calle", nil, "Banfield" ] ],
      "TIPOS_DE_ENVASE" => [ [ "E", "Envase", "water_20l" ], [ "E", "Otro", "water_20l" ] ],
      "PRODUCTOS" => [ [ "P", "Agua", "pack", "12,345", "E", 0, "Sí", "water_12l" ], [ "P", "Otro", "foo", 1, nil, 2, "quizás" ] ],
      "CONSUMOS_HABITUALES" => [ [ "001", "P", -1, nil ], [ "001", "P", nil, nil ], [ "999", "X", 1, nil ] ],
      "ENVASES_INICIALES" => [ [ "001", "E", 0 ], [ "001", "E", 0 ] ],
      "RECORRIDOS" => [ [ "999", "Ana", "Lunes", "Quincenal", "2027-01-05", 1, nil ], [ "999", "Ana", "Lunes", "Semanal", nil, 1, nil ] ]
    }
    with_sheets(sheets) do |path|
      errors = parse(path).errors
      [ [ "CLIENTES", 2, "Código cliente" ], [ "CLIENTES", 2, "Deuda inicial" ],
        [ "PRODUCTOS", 2, "Precio en ARS" ], [ "PRODUCTOS", 2, "Identidad histórica" ],
        [ "PRODUCTOS", 3, "Unidad de venta" ], [ "PRODUCTOS", 3, "Activo" ],
        [ "TIPOS_DE_ENVASE", 2, "Identidad histórica" ], [ "CONSUMOS_HABITUALES", 2, "Cantidad habitual" ],
        [ "CONSUMOS_HABITUALES", 3, "Código producto" ], [ "CONSUMOS_HABITUALES", 4, "Código cliente" ],
        [ "ENVASES_INICIALES", 3, "Código tipo de envase" ], [ "RECORRIDOS", 2, "Fecha de próxima visita" ],
        [ "RECORRIDOS", 3, "Orden habitual" ] ].each do |location|
        assert errors.any? { |error| error.values_at(:sheet, :row, :column) == location }, "Falta error #{location.inspect}: #{errors.inspect}"
      end
      assert errors.all? { |error| error.keys == %i[sheet row column value message] && error[:message].present? }
    end
  end

  test "rechaza códigos numéricos, encabezados incorrectos y archivos inválidos" do
    with_sheets({ "CLIENTES" => [ [ 7, "Cliente", nil, "Calle", nil, "Banfield" ] ] }, numeric: true) do |path|
      assert parse(path).errors.any? { |error| error[:column] == "Código cliente" && error[:value] == 7 }
    end
    with_sheets({ "PRODUCTOS" => [] }, bad_header: true) do |path|
      assert parse(path).errors.any? { |error| error[:sheet] == "PRODUCTOS" && error[:row] == 1 }
    end
    assert_equal "ARCHIVO", Imports::ParseWaterWorkbookV2.new(io: StringIO.new("no es xlsx")).call.errors.first[:sheet]
    assert_equal "ARCHIVO", Imports::ParseWaterWorkbookV2.new(io: StringIO.new("a" * (5.megabytes + 1))).call.errors.first[:sheet]
  end

  test "rechaza fórmulas sin resultado almacenado y hojas que superan el máximo" do
    Tempfile.create([ "agua_v2_limites", ".xlsx" ]) do |file|
      File.binwrite(file.path, File.binread(TEMPLATE))
      Zip::File.open(file.path) do |zip|
        xml = sheet_xml([ HEADERS.fetch("CLIENTES") ], numeric: false)
        xml = xml.sub("</sheetData>", '<row r="2"><c r="A2"><f>1+1</f></c></row></sheetData>')
        zip.get_output_stream("xl/worksheets/sheet1.xml") { |stream| stream.write(xml) }
      end
      assert parse(file.path).errors.any? { |e| e.values_at(:sheet, :row, :column, :value) == [ "CLIENTES", 2, "Código cliente", "=1+1" ] }
      Zip::File.open(file.path) do |zip|
        xml = sheet_xml([ HEADERS.fetch("CLIENTES") ], numeric: false)
        xml = xml.sub("</sheetData>", '<row r="10002"><c r="A10002" t="inlineStr"><is><t>x</t></is></c></row></sheetData>')
        zip.get_output_stream("xl/worksheets/sheet1.xml") { |stream| stream.write(xml) }
      end
      assert parse(file.path).errors.any? { |e| e.values_at(:sheet, :column) == [ "CLIENTES", "Tamaño" ] }
    end
  end

  test "detecta cada tipo de fórmula por la relación real entre hoja y XML" do
    Tempfile.create([ "formulas", ".xlsx" ]) do |file|
      File.binwrite(file.path, File.binread(FIXTURE))
      Zip::File.open(file.path) do |zip|
        original = zip.read("xl/worksheets/sheet1.xml")
        formulas = <<~XML.delete("\n")
          <row r="600"><c r="A600"><f>1+1</f></c><c r="B600"><f>2+2</f><v>4</v></c>
          <c r="C600" t="str"><f>IF(1,"","x")</f><v></v></c>
          <c r="D600"><f t="shared" si="0">A1+1</f></c><c r="E600"><f t="shared" si="0"/></c>
          <c r="F600"><f t="array" ref="F600:F601">SUM(A1:A2)</f></c><c r="AZ600"><f>1</f></c></row>
        XML
        original = original.sub("</sheetData>", "#{formulas}</sheetData>")
        original = original.sub(/<c r="A1"[^>]*>.*?<\/c>/, '<c r="A1"><f>1</f><v>1</v></c>')
        original = original.sub('<row r="1">', '<row r="1"><c r="Z1"><f>1</f></c>')
        zip.get_output_stream("xl/worksheets/clientes_alternativo.xml") { |stream| stream.write(original) }
        rels = zip.read("xl/_rels/workbook.xml.rels").sub("/xl/worksheets/sheet1.xml", "/xl/worksheets/clientes_alternativo.xml")
        zip.get_output_stream("xl/_rels/workbook.xml.rels") { |stream| stream.write(rels) }
        instructions = zip.read("xl/worksheets/sheet7.xml").sub("</sheetData>", '<row r="900"><c r="K900"><f>3</f></c></row></sheetData>')
        zip.get_output_stream("xl/worksheets/sheet7.xml") { |stream| stream.write(instructions) }
      end
      errors = parse(file.path).errors
      [ [ "CLIENTES", 600, "Código cliente" ], [ "CLIENTES", 600, "Nombre" ],
        [ "CLIENTES", 600, "Teléfono" ], [ "CLIENTES", 600, "Calle" ],
        [ "CLIENTES", 600, "Altura" ], [ "CLIENTES", 600, "Localidad" ],
        [ "CLIENTES", 600, "Columna AZ" ], [ "CLIENTES", 1, "Código cliente" ], [ "CLIENTES", 1, "Columna Z" ],
        [ "INSTRUCCIONES", 900, "Columna K" ] ].each do |location|
        assert errors.any? { |e| e.values_at(:sheet, :row, :column) == location && e[:message].include?("fórmulas") }, location.inspect
      end
    end
  end

  test "conserva omisiones y valores explícitos y difiere configuración parcial" do
    sheets = {
      "CLIENTES" => [ [ "0007" ] ],
      "TIPOS_DE_ENVASE" => [ [ "E" ], [ "H", nil, "water_20l" ] ],
      "PRODUCTOS" => [ [ "P1", nil, nil, nil, "E", nil, nil ], [ "P2", nil, nil, 0, nil, 3, "No" ],
        [ "P3", nil, nil, nil, nil, nil, "Sí" ], [ "H1", nil, nil, nil, nil, nil, nil, "water_20l" ] ],
      "CONSUMOS_HABITUALES" => [ [ "0007", "P1", nil, nil ] ],
      "ENVASES_INICIALES" => [ [ "0007", "E", nil ] ],
      "RECORRIDOS" => [ [ "0007", nil, "Lunes", "Quincenal", nil, nil, nil ] ]
    }
    with_sheets(sheets) do |path|
      result = parse(path)
      assert_empty result.errors
      assert_equal "0007", result.clients.first[:data]["Código cliente"]
      assert_nil result.clients.first[:data]["Nombre"]
      assert_nil result.products.first[:data]["Precio en ARS"]
      assert_nil result.products.first[:data]["Activo"]
      assert_equal BigDecimal("0"), result.products[1][:data]["Precio en ARS"]
      assert_equal false, result.products[1][:data]["Activo"]
      assert_equal true, result.products[2][:data]["Activo"]
      assert_nil result.routes.first[:data]["Fecha de próxima visita"]
      assert_nil result.usual_consumptions.first[:data]["Cantidad habitual"]
    end
  end

  test "interpreta booleanos nativos sólo en Activo y rechaza ambos valores en otras columnas" do
    sheets = {
      "CLIENTES" => [ [ "0001", false, true, nil, nil, nil, nil, nil, false, true ], [ false ] ],
      "TIPOS_DE_ENVASE" => [ [ "E" ], [ false ] ],
      "PRODUCTOS" => [ [ "P1", nil, nil, false, "E", true, false ], [ "P2", nil, nil, true, false, false, true ], [ false ] ],
      "CONSUMOS_HABITUALES" => [ [ "0001", "P1", false, true ] ],
      "ENVASES_INICIALES" => [ [ "0001", "E", false ] ],
      "RECORRIDOS" => [ [ "0001", false, "Lunes", false, false, false, false ] ]
    }
    with_sheets(sheets) do |path|
      result = parse(path)
      assert_equal false, result.products.first[:data]["Activo"]
      assert_equal true, result.products.second[:data]["Activo"]
      [ [ "CLIENTES", 2, "Nombre", false ], [ "CLIENTES", 2, "Teléfono", true ],
        [ "CLIENTES", 2, "Deuda inicial", false ], [ "CLIENTES", 3, "Código cliente", false ],
        [ "TIPOS_DE_ENVASE", 3, "Código tipo de envase", false ], [ "PRODUCTOS", 2, "Precio en ARS", false ],
        [ "PRODUCTOS", 2, "Envases por unidad de venta", true ], [ "PRODUCTOS", 3, "Código tipo de envase", false ],
        [ "PRODUCTOS", 4, "Código producto", false ], [ "CONSUMOS_HABITUALES", 2, "Cantidad habitual", false ],
        [ "CONSUMOS_HABITUALES", 2, "Precio especial en ARS", true ], [ "ENVASES_INICIALES", 2, "Cantidad inicial", false ],
        [ "RECORRIDOS", 2, "Repartidor", false ], [ "RECORRIDOS", 2, "Frecuencia", false ],
        [ "RECORRIDOS", 2, "Fecha de próxima visita", false ], [ "RECORRIDOS", 2, "Orden habitual", false ],
        [ "RECORRIDOS", 2, "Franja horaria", false ] ].each do |location|
        assert result.errors.any? { |error| error.values_at(:sheet, :row, :column, :value) == location && error[:message].include?("booleano") }, location.inspect
      end
    end
  end

  test "rechaza valores históricos explícitamente incompatibles" do
    sheets = { "TIPOS_DE_ENVASE" => [ [ "E", "Otro", "water_12l" ] ],
      "PRODUCTOS" => [ [ "P", nil, "pack", nil, "E", 2, nil, "water_20l" ] ] }
    with_sheets(sheets) do |path|
      assert parse(path).errors.any? { |error| error.values_at(:sheet, :row, :column) == [ "PRODUCTOS", 2, "Identidad histórica" ] }
    end
  end

  test "rechaza XML dañado, entidades y relaciones externas sin acceder a recursos" do
    [ "<worksheet>", '<!DOCTYPE worksheet [<!ENTITY x SYSTEM "file:///etc/passwd">]><worksheet>&x;</worksheet>' ].each do |xml|
      Tempfile.create([ "dañado", ".xlsx" ]) do |file|
        File.binwrite(file.path, File.binread(TEMPLATE))
        Zip::File.open(file.path) do |zip|
          zip.get_output_stream("xl/worksheets/sheet1.xml") { |stream| stream.write(xml) }
        end
        assert parse(file.path).errors.any? { |error| error[:sheet] == "ARCHIVO" }
      end
    end
    Tempfile.create([ "relacion_externa", ".xlsx" ]) do |file|
      File.binwrite(file.path, File.binread(TEMPLATE))
      Zip::File.open(file.path) do |zip|
        rels = zip.read("xl/_rels/workbook.xml.rels").sub('Target="/xl/worksheets/sheet1.xml"', 'Target="https://example.invalid/x.xml" TargetMode="External"')
        zip.get_output_stream("xl/_rels/workbook.xml.rels") { |stream| stream.write(rels) }
      end
      assert parse(file.path).errors.any? { |error| error[:sheet] == "ARCHIVO" }
    end
  end

  test "detecta conflictos semanales y respeta fases quincenales alternadas" do
    clients = (1..3).map { |n| [ n.to_s, "Cliente", nil, "Calle", nil, "Banfield" ] }
    routes = [ [ "1", "Ana", "Lunes", "Quincenal", "2027-01-04", 1 ], [ "2", "Ana", "Lunes", "Quincenal", "2027-01-11", 1 ] ]
    with_sheets({ "CLIENTES" => clients, "RECORRIDOS" => routes }) { |path| assert_empty parse(path).errors }
    routes << [ "3", "Ana", "Lunes", "Semanal", nil, 1 ]
    with_sheets({ "CLIENTES" => clients, "RECORRIDOS" => routes }) do |path|
      assert parse(path).errors.any? { |error| error.values_at(:sheet, :row, :column) == [ "RECORRIDOS", 4, "Orden habitual" ] }
    end
  end

  private

  def parse(path)
    File.open(path, "rb") { |io| Imports::ParseWaterWorkbookV2.new(io: io).call }
  end

  def with_sheets(sheets, numeric: false, bad_header: false)
    Tempfile.create([ "agua_v2_test", ".xlsx" ]) do |file|
      File.binwrite(file.path, File.binread(TEMPLATE))
      Zip::File.open(file.path) do |zip|
        sheets.each do |name, rows|
          headers = HEADERS.fetch(name).dup
          headers[0] = "Incorrecto" if bad_header
          index = HEADERS.keys.index(name) + 1
          zip.get_output_stream("xl/worksheets/sheet#{index}.xml") { |stream| stream.write(sheet_xml([ headers ] + rows, numeric: numeric)) }
        end
      end
      yield file.path
    end
  end

  def sheet_xml(rows, numeric:)
    body = rows.each_with_index.map do |row, index|
      cells = row.each_with_index.filter_map do |value, column|
        next if value.nil?
        ref = "#{('A'.ord + column).chr}#{index + 1}"
        if value == true || value == false
          "<c r=\"#{ref}\" t=\"b\"><v>#{value ? 1 : 0}</v></c>"
        elsif numeric && value.is_a?(Numeric)
          "<c r=\"#{ref}\"><v>#{value}</v></c>"
        else
          "<c r=\"#{ref}\" t=\"inlineStr\"><is><t>#{CGI.escapeHTML(value.to_s)}</t></is></c>"
        end
      end.join
      "<row r=\"#{index + 1}\">#{cells}</row>"
    end.join
    %(<?xml version="1.0"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>#{body}</sheetData></worksheet>)
  end
end
