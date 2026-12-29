require "cgi"
require "zip"

database = ActiveRecord::Base.connection_db_config.database
raise "Usá una base de test aislada" unless Rails.env.test? && database.match?(/\Arutahoy_test_[a-z0-9_]+\z/)

rows = [ Imports::ParseWaterWorkbookV2::HEADERS.fetch("CLIENTES") ]
100.times do |index|
  rows << [ "FIC-#{format('%03d', index + 1)}", "Cliente ficticio #{format('%03d', index + 1)}", nil,
    "Calle ficticia #{index % 12 + 1}", (100 + index).to_s, %w[Morón Haedo Castelar Ituzaingó][index % 4] ]
end
xml_rows = rows.each_with_index.map do |row, index|
  cells = row.each_with_index.filter_map do |value, column|
    next if value.nil?

    "<c r=\"#{('A'.ord + column).chr}#{index + 1}\" t=\"inlineStr\"><is><t>#{CGI.escapeHTML(value.to_s)}</t></is></c>"
  end.join
  "<row r=\"#{index + 1}\">#{cells}</row>"
end.join
xml = %(<?xml version="1.0"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>#{xml_rows}</sheetData></worksheet>)
path = Rails.root.join("tmp/first_water_import.xlsx")
File.binwrite(path, Rails.root.join("app/assets/templates/plantilla_importacion_agua_v2.xlsx").binread)
Zip::File.open(path) { |zip| zip.get_output_stream("xl/worksheets/sheet1.xml") { |stream| stream.write(xml) } }
puts path
