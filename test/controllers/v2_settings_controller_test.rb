require "test_helper"

class V2SettingsControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  test "configuration uses the approved settings structure and persists controls" do
    get edit_company_settings_path
    assert_response :success
    assert_select "h1", text: "Configuración"
    assert_select ".settingsView.fleetSettings"
    assert_select "[role=switch][name='company[vehicles_enabled]']"
    assert_select "[role=switch][name='company[work_schedule_enabled]']"
    assert_select "[role=switch][name='company[capacity_control_enabled]']", count: 0
    assert_select "#depotForm"
    assert_select "#depotMap"
    assert_select "select#country[name='company[country_code]'] option[value='ar'][selected]", text: "Argentina"

    patch routing_settings_path, params: { company: { vehicles_enabled: "1" } }
    assert_redirected_to edit_company_settings_path
    assert companies(:one).reload.vehicles_enabled?
    get edit_company_settings_path
    assert_select "[role=switch][name='company[capacity_control_enabled]']"

    patch routing_settings_path, params: { company: { capacity_control_enabled: "0", work_schedule_enabled: "0",
      routing_service_minutes: 12, reload_minutes: 15, country_code: "uy" } }
    assert_redirected_to edit_company_settings_path
    company = companies(:one).reload
    assert_not company.capacity_control_enabled?
    assert_not company.work_schedule_enabled?
    assert_equal 12, company.routing_service_minutes
    assert_equal 15, company.reload_minutes
    assert_equal "uy", company.country_code
    get edit_company_settings_path
    assert_select "select#country option[value='uy'][selected]", text: "Uruguay"
  end

  test "depot coordinates save together and invalid values leave the prior point intact" do
    patch routing_settings_path, params: { company: { depot_latitude: -34.7583, depot_longitude: -58.4148 } }
    assert_redirected_to edit_company_settings_path
    company = companies(:one).reload
    assert_in_delta(-34.7583, company.depot_latitude.to_f)
    assert_in_delta(-58.4148, company.depot_longitude.to_f)
    patch routing_settings_path, params: { company: { depot_latitude: 95, depot_longitude: -58.4148 } }
    assert_response :unprocessable_entity
    assert_select ".bad[role=alert]"
    assert_in_delta(-34.7583, company.reload.depot_latitude.to_f)
  end

  test "another company remains unchanged and drivers cannot change rules" do
    other = companies(:two)
    before = other.attributes.slice("vehicles_enabled", "capacity_control_enabled", "work_schedule_enabled", "reload_minutes")
    patch routing_settings_path, params: { company: { vehicles_enabled: "1", reload_minutes: 20 } }
    assert_equal before, other.reload.attributes.slice(*before.keys)
    sign_in_as users(:driver)
    get edit_company_settings_path
    assert_response :forbidden
    patch routing_settings_path, params: { company: { vehicles_enabled: "0" } }
    assert_response :forbidden
    assert companies(:one).reload.vehicles_enabled?
  end
end
