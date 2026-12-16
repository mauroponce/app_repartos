require "test_helper"

class Localities::CatalogTest < ActiveSupport::TestCase
  ENTRIES = [
    { "georef_id" => "0600001", "province_code" => "AR-B", "province_name" => "Buenos Aires", "department_name" => "Avellaneda", "name" => "Gerli", "latitude" => -34.68, "longitude" => -58.38 },
    { "georef_id" => "0600002", "province_code" => "AR-B", "province_name" => "Buenos Aires", "department_name" => "Lanús", "name" => "Gerli", "latitude" => -34.69, "longitude" => -58.39 },
    { "georef_id" => "0600003", "province_code" => "AR-B", "province_name" => "Buenos Aires", "department_name" => "Lomas de Zamora", "name" => "Banfield", "latitude" => -34.74, "longitude" => -58.39 }
  ].freeze

  setup do
    @path = Rails.root.join("tmp/test_ar_localities_#{Process.pid}.json")
    Localities::Catalog.write(ENTRIES, path: @path)
  end

  teardown { File.delete(@path) if File.exist?(@path) }

  test "load! es idempotente" do
    Localities::Catalog.load!(path: @path)
    assert_no_difference -> { Locality.count } do
      Localities::Catalog.load!(path: @path)
    end
    assert_equal 3, Locality.count
    assert Locality.find_by(georef_id: "0600002").name_ambiguous?
  end

  test "reconcilia localidades previas sin georef_id preservando clientes" do
    legacy = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Banfield")
    company = Company.create!(name: "Legacy SA", province_name: "Buenos Aires")
    customer = company.customers.create!(name: "Kiosco", street: "Alsina", locality: legacy)

    Localities::Catalog.load!(path: @path)

    assert_equal "0600003", legacy.reload.georef_id
    assert_equal legacy.id, customer.reload.locality_id
    assert_equal 3, Locality.count
  end

  test "from_georef mapea provincia a ISO y acorta Tierra del Fuego" do
    entry = Localities::Catalog.from_georef([
      { "id" => "94007010", "nombre" => "Ushuaia", "provincia" => { "id" => "94", "nombre" => "Tierra del Fuego, Antártida e Islas del Atlántico Sur" },
        "departamento" => { "nombre" => "Ushuaia" }, "centroide" => { "lat" => -54.8, "lon" => -68.3 } }
    ]).first
    assert_equal "AR-V", entry["province_code"]
    assert_equal "Tierra del Fuego", entry["province_name"]
  end
end
