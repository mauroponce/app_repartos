require "test_helper"

class AdminOverviewControllerTest < ActionDispatch::IntegrationTest
  test "the v2 overview sections render real tenant data without calendar UI" do
    sign_in_as users(:one)
    company = companies(:one)
    vehicle = company.vehicles.create!(name: "Kangoo de prueba", package_capacity: 80)

    [ admin_agenda_path, admin_assignments_path, admin_weekly_routes_path,
      admin_sheets_path, admin_daily_report_path, admin_fleet_usage_path ].each do |path|
      get path, params: { date: "2026-12-14" }
      assert_response :success, path
      assert_select "nav.modTabs"
      assert_select "#directory"
      assert_select "#calendar", false
    end
    assert_select "td", text: /Kangoo de prueba/
  end

  test "driver cannot open admin overview and invalid dates fail" do
    sign_in_as users(:driver)
    get admin_assignments_path
    assert_response :forbidden

    sign_in_as users(:one)
    get admin_assignments_path, params: { date: "mañana" }
    assert_response :bad_request
  end
end
