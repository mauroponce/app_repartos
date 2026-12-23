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
    assert_empty parse(TEMPLATE).errors
  end

  test "procesa 300 clientes sin escrituras y preserva ceros y desconocidos" do
    writes = []
    subscriber = ActiveSupport::Notifications.subscribe("sql.active_record") do |*, payload|
      writes << payload[:sql] if payload[:sql].match?(/\A\s*(INSERT|UPDATE|DELETE|TRUNCATE)\b/i)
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
        xml = xml.sub("</sheetData>", '<row r="2"><c r="A2"><f>1+1</f><v></v></c></row></sheetData>')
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
        if numeric && value.is_a?(Numeric)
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
