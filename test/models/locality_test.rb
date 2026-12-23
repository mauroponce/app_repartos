require "test_helper"

class LocalityTest < ActiveSupport::TestCase
  setup do
    @gerli_avellaneda = Locality.create!(georef_id: "1", province_code: "AR-B", province_name: "Buenos Aires", department_name: "Avellaneda", name: "Gerli")
    @gerli_lanus = Locality.create!(georef_id: "2", province_code: "AR-B", province_name: "Buenos Aires", department_name: "Lanús", name: "Gerli")
    @banfield = Locality.create!(georef_id: "3", province_code: "AR-B", province_name: "Buenos Aires", department_name: "Lomas de Zamora", name: "Banfield")
    @palermo = Locality.create!(georef_id: "4", province_code: "AR-C", province_name: "Ciudad Autónoma de Buenos Aires", department_name: "Comuna 14", name: "Palermo")
    Locality.refresh_ambiguity!
  end

  test "permite nombres repetidos dentro de una provincia y los marca como ambiguos" do
    assert @gerli_avellaneda.reload.name_ambiguous?
    assert_not @banfield.reload.name_ambiguous?
    assert_equal "Gerli (Avellaneda)", @gerli_avellaneda.reload.label
    assert_equal "Gerli (Lanús)", @gerli_lanus.reload.label
    assert_equal "Banfield", @banfield.reload.label
  end

  test "find_in_province matchea exacto y devuelve nil si es ambiguo" do
    assert_equal @banfield, Locality.find_in_province("Buenos Aires", "banfíeld")
    assert_nil Locality.find_in_province("Buenos Aires", "Gerli")
    assert_nil Locality.find_in_province("Buenos Aires", "Banf") # sin coincidencias parciales
  end

  test "find_in_province acepta varias provincias (AMBA)" do
    assert_equal @palermo, Locality.find_in_province(Locality::AMBA_PROVINCES, "Palermo")
    assert_nil Locality.find_in_province([ "Buenos Aires" ], "Palermo")
  end
end
