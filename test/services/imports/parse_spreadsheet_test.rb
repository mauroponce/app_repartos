require "test_helper"
require "stringio"

class Imports::ParseSpreadsheetTest < ActiveSupport::TestCase
  test "extracts optional water balances and flags invalid values" do
    csv = "nombre;calle;localidad;saldo_inicial_20l;saldo_inicial_12l\nAgua;Mitre;Banfield;3;2\n"
    rows = Imports::ParseSpreadsheet.new(io: StringIO.new(csv), filename: "clientes.csv").call
    assert_equal "3", rows.first[:extracted][:water_initial_20l]
    assert_equal "2", rows.first[:extracted][:water_initial_12l]
    assert_equal [ { water_initial_20l: 3, water_initial_12l: 2, water_usual_20l: nil, water_usual_12l: nil }, nil ],
      Imports::WaterQuantities.parse(rows.first[:extracted], enabled: true)
    assert Imports::WaterQuantities.parse({ water_initial_20l: "-1" }, enabled: true).last.present?
  end
  SAMPLE_XLSX_PATH = Rails.root.join("docs/samples/clientes_importacion_rutahoy.xlsx")

  test "rechaza una hoja Recorridos que todavía no puede procesar" do
    Tempfile.create([ "clientes_con_recorridos", ".xlsx" ]) do |file|
      file.binmode
      file.write(File.binread(SAMPLE_XLSX_PATH))
      file.flush
      Zip::File.open(file.path) do |zip|
        xml = zip.read("xl/workbook.xml").sub(/(<sheet\b[^>]*\bname=")[^"]+"/, '\1Recorridos"')
        zip.get_output_stream("xl/workbook.xml") { |stream| stream.write(xml) }
      end
      File.open(file.path, "rb") do |input|
        error = assert_raises(ArgumentError) { Imports::ParseSpreadsheet.new(io: input, filename: "clientes.xlsx").call }
        assert_match(/Recorridos/, error.message)
      end
    end
  end

  test "parsea la primera hoja del archivo .xlsx de ejemplo con roo preservando encabezados originales" do
    assert File.exist?(SAMPLE_XLSX_PATH), "Debe existir docs/samples/clientes_importacion_rutahoy.xlsx"

    rows = File.open(SAMPLE_XLSX_PATH, "rb") do |io|
      Imports::ParseSpreadsheet.new(io: io, filename: "clientes_importacion_rutahoy.xlsx").call
    end

    assert_equal 15, rows.size

    first = rows.first
    assert_equal 2, first[:row_number]
    assert_equal "C-001", first[:raw_data]["Codigo"]
    assert_equal "Panadería La Espiga de Oro", first[:raw_data]["Nombre / Razon Social"]
    assert_equal "Av. Hipólito Yrigoyen 8420", first[:raw_data]["Direccion"]
    assert_equal "Lomas de Zamora", first[:raw_data]["Localidad"]
    assert_equal "Juan", first[:raw_data]["Chofer Habitual"]
    assert_equal "Juan", first[:extracted][:usual_driver]
    assert_equal "Lunes, Jueves", first[:raw_data]["Dias de Entrega"]
    assert_equal "Semanal", first[:raw_data]["Frecuencia"]
    assert_equal "Mañana", first[:raw_data]["Franja Horaria"]
    assert_equal "12", first[:raw_data]["Bultos Habituales"]

    assert_equal "Panadería La Espiga de Oro", first[:extracted][:name]
    assert_equal "Av. Hipólito Yrigoyen", first[:extracted][:street]
    assert_equal "8420", first[:extracted][:street_number]
    assert_equal "Esq. Gorriti", first[:extracted][:address_details]

    # Fila con intersección sin altura ("Camino Negro y Recondo")
    intersection_row = rows.find { |r| r[:raw_data]["Codigo"] == "C-010" }
    assert_equal "Camino Negro y Recondo", intersection_row[:extracted][:street]
    assert_nil intersection_row[:extracted][:street_number]

    # Fila con "Calle Falsa s/n" -> limpia s/n y deja street_number nil
    sn_row = rows.find { |r| r[:raw_data]["Codigo"] == "C-013" }
    assert_equal "Calle Falsa", sn_row[:extracted][:street]
    assert_nil sn_row[:extracted][:street_number]
  end
end
