require "test_helper"
require "cgi"
require "tempfile"
require "zip"

class Imports::ParseWaterWorkbookTest < ActiveSupport::TestCase
  TEMPLATE = Rails.root.join("app/assets/templates/plantilla_importacion_agua.xlsx")
  CLIENTS = Imports::ParseWaterWorkbook::CLIENT_HEADERS
  ROUTES = Imports::ParseWaterWorkbook::ROUTE_HEADERS

  test "la plantilla tiene tres hojas, encabezados exactos y datos vacíos" do
    book = Roo::Excelx.new(TEMPLATE.to_s)
    assert_equal %w[CLIENTES RECORRIDOS INSTRUCCIONES], book.sheets
    assert_equal CLIENTS, book.sheet("CLIENTES").row(1)
    assert_equal ROUTES, book.sheet("RECORRIDOS").row(1)
    assert_nil book.sheet("CLIENTES").cell(2, 1)
    assert_nil book.sheet("RECORRIDOS").cell(2, 1)
    assert_operator book.sheet("INSTRUCCIONES").last_row, :>, 10
    assert_empty parse(TEMPLATE).errors
  end

  test "vincula varios clientes y recorridos preservando ceros, nulos e importes" do
    clients = [ client("0007", "Pérez", 0, nil), client("0042", "López", nil, 2) ]
    routes = [ route("0007", "Ana", "Lunes", "Semanal", "2026-01-05", "1"),
      route("0007", "Luis", "Miércoles", "Quincenal", "07/01/2026", "2"),
      route("0042", "Ana", "Lunes", "Semanal", nil, "2") ]
    with_workbook(clients, routes) do |path|
      result = parse(path)
      assert_empty result.errors
      assert_equal %w[0007 0042], result.clients.map { |row| row[:data]["Código cliente"] }
      assert_equal 2, result.clients.first[:routes].size
      assert_equal 0, result.clients.first[:data]["Envases iniciales 20 L"]
      assert_nil result.clients.first[:data]["Envases iniciales 12 L"]
      assert_equal Date.new(2026, 1, 7), result.routes[1][:data]["Fecha de próxima visita"]
      assert_equal BigDecimal("1234.50"), result.clients.first[:data]["Deuda inicial"]
    end
  end

  test "identifica duplicados, referencias y valores inválidos con hoja fila y columna" do
    clients = [ client("001", "A", "-1", nil), client("001", "B", nil, nil) ]
    routes = [ route("001", "Ana", "Lunes", "cada 12 días", "2026-01-07", "0"),
      route("001", "Ana", "Lunes", "Quincenal", nil, "1"), route("999", "Ana", "Lunes", "Semanal", nil, "1") ]
    with_workbook(clients, routes) do |path|
      errors = parse(path).errors
      assert errors.any? { |e| e.values_at(:sheet, :row, :column) == [ "CLIENTES", 2, "Código cliente" ] }
      assert errors.any? { |e| e.values_at(:sheet, :row, :column) == [ "CLIENTES", 2, "Envases iniciales 20 L" ] }
      assert errors.any? { |e| e.values_at(:sheet, :row, :column) == [ "RECORRIDOS", 2, "Frecuencia" ] }
      assert errors.any? { |e| e.values_at(:sheet, :row, :column) == [ "RECORRIDOS", 2, "Fecha de próxima visita" ] }
      assert errors.any? { |e| e.values_at(:sheet, :row, :column) == [ "RECORRIDOS", 3, "Día de entrega" ] }
      assert errors.any? { |e| e.values_at(:sheet, :row, :column) == [ "RECORRIDOS", 3, "Fecha de próxima visita" ] }
      assert errors.any? { |e| e.values_at(:sheet, :row, :column) == [ "RECORRIDOS", 4, "Código cliente" ] }
      assert errors.any? { |e| e.values_at(:sheet, :row, :column) == [ "RECORRIDOS", 4, "Orden habitual" ] }
    end
  end

  test "órdenes quincenales alternados no chocan; semanal sí coincide" do
    clients = [ client("1", "A", nil, nil), client("2", "B", nil, nil), client("3", "C", nil, nil) ]
    first = route("1", "Ana", "Lunes", "Quincenal", "2026-12-28", "1")
    alternate = route("2", "Ana", "Lunes", "Quincenal", "2027-01-04", "1")
    with_workbook(clients, [ first, alternate ]) do |path|
      assert_empty parse(path).errors
    end
    weekly = route("3", "Ana", "Lunes", "Semanal", nil, "1")
    with_workbook(clients, [ first, alternate, weekly ]) do |path|
      assert parse(path).errors.any? { |error| error.values_at(:row, :column) == [ 4, "Orden habitual" ] }
    end
    alternate[4] = "2027-01-11"
    with_workbook(clients, [ first, alternate ]) do |path|
      assert parse(path).errors.any? { |error| error.values_at(:row, :column) == [ 3, "Orden habitual" ] }
    end
  end

  test "rechaza fechas inexistentes, montos ambiguos y deuda con saldo positivo" do
    first = client("001", "Casa", nil, nil)
    first[12] = "1.234"
    second = client("002", "Otra", nil, nil)
    second[12] = "100"
    second[13] = "25"
    with_workbook([ first, second ], [ route("001", "Ana", "Lunes", "Quincenal", "31/02/2026", "1") ]) do |path|
      errors = parse(path).errors
      assert errors.any? { |e| e.values_at(:sheet, :row, :column) == [ "CLIENTES", 2, "Deuda inicial" ] }
      assert errors.any? { |e| e.values_at(:sheet, :row, :column) == [ "CLIENTES", 3, "Saldo a favor inicial" ] }
      assert errors.any? { |e| e.values_at(:sheet, :row, :column) == [ "RECORRIDOS", 2, "Fecha de próxima visita" ] }
    end
  end

  test "rechaza encabezados incorrectos" do
    with_workbook([], [], client_headers: CLIENTS.reverse) do |path|
      assert parse(path).errors.any? { |e| e[:sheet] == "CLIENTES" && e[:row] == 1 }
    end
  end

  test "lee 300 clientes y sus recorridos sin persistir registros" do
    clients = (1..300).map { |n| client(format("%04d", n), "Cliente #{n}", nil, nil) }
    routes = (1..300).map { |n| route(format("%04d", n), "Ana", "Lunes", "Semanal", nil, n.to_s) }
    with_workbook(clients, routes) do |path|
      assert_no_difference "Customer.count" do
        result = parse(path)
        assert_empty result.errors
        assert_equal 300, result.clients.size
        assert_equal 300, result.routes.size
        assert_equal "0001", result.routes.first[:data]["Código cliente"]
      end
    end
  end

  private

  def client(code, name, initial20, initial12)
    [ code, name, nil, "Ruta 3", "s/n", "Banfield", nil, nil, nil, nil, initial20, initial12, "1234,50", nil ]
  end

  def route(code, driver, day, frequency, date, order)
    [ code, driver, day, frequency, date, order, "08:00 a 12:00" ]
  end

  def parse(path)
    File.open(path, "rb") { |io| Imports::ParseWaterWorkbook.new(io: io).call }
  end

  def with_workbook(clients, routes, client_headers: CLIENTS)
    Tempfile.create([ "plantilla_test", ".xlsx" ]) do |file|
      File.binwrite(file.path, File.binread(TEMPLATE))
      Zip::File.open(file.path) do |zip|
        [ [ client_headers, clients ], [ ROUTES, routes ] ].each_with_index do |(headers, rows), index|
          zip.get_output_stream("xl/worksheets/sheet#{index + 1}.xml") { |stream| stream.write(sheet_xml([ headers ] + rows)) }
        end
      end
      yield file.path
    end
  end

  def sheet_xml(rows)
    body = rows.each_with_index.map do |row, index|
      cells = row.each_with_index.filter_map do |value, column|
        next if value.nil?
        ref = "#{('A'.ord + column).chr}#{index + 1}"
        "<c r=\"#{ref}\" t=\"inlineStr\"><is><t>#{CGI.escapeHTML(value.to_s)}</t></is></c>"
      end.join
      "<row r=\"#{index + 1}\">#{cells}</row>"
    end.join
    %(<?xml version="1.0"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>#{body}</sheetData></worksheet>)
  end
end
