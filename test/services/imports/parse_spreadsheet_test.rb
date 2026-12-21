require "test_helper"

class Imports::ParseSpreadsheetTest < ActiveSupport::TestCase
  SAMPLE_XLSX_PATH = Rails.root.join("docs/samples/clientes_importacion_rutahoy.xlsx")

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
