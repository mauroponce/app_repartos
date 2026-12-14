require "test_helper"

class CobaltoThemeControllerTest < ActionDispatch::IntegrationTest
  test "access and platform load the shared prepaint script and switch" do
    get new_session_path
    assert_response :success
    assert_select "head script[src*='theme_boot']", count: 1
    assert_select "head link[href*='cobalto']", count: 1
    assert_select "meta[name='theme-color'][content='#12151C']"
    assert_select "[data-theme-choice='light']", count: 1
    assert_select "[data-theme-choice='dark']", count: 1
    assert_select ".auth-brand .brand-logo-symbol path[fill='var(--brand)']", count: 1
    assert_select ".auth-brand .brand-logo-name g[fill='var(--text)']", count: 1
    assert_select ".auth-brand .brand-accessible", text: "RutaHoy"

    get new_platform_session_path
    assert_response :success
    assert_select "[data-theme-choice='light']", count: 1
    assert_select "[data-theme-choice='dark']", count: 1
    assert_select ".auth-brand .brand-logo-symbol", count: 1
  end

  test "administration has one switch in navigation and selectable appearance previews" do
    sign_in_as users(:one)
    get edit_company_settings_path
    assert_response :success
    assert_select "aside.sidebar [data-theme-toggle]", count: 1
    assert_select "aside.sidebar a.sidebar-logo[aria-label='RutaHoy, Planificar rutas'] .brand-logo-symbol", count: 1
    assert_select "aside.sidebar .sidebar-logo .brand-logo-name", count: 1
    assert_select ".appearance-example-logo .brand-logo-symbol", count: 2
    assert_select ".appearance-option[data-theme-choice]", count: 2
    assert_select ".appearance-example--light", count: 1
    assert_select ".appearance-example--dark", count: 1
    assert_select "form[action='#{company_settings_path}']", count: 1
    assert_select "form[action='#{routing_settings_path}']", count: 1
  end

  test "driver has the shared switch without access to company settings" do
    sign_in_as users(:driver)
    get repartidor_root_path
    assert_response :success
    assert_select "body[data-app-surface='driver'] .header [data-theme-choice]", count: 2
    assert_select ".header-left .brand-logo-symbol", count: 1
    assert_select ".header-left .brand-logo-name", count: 1
    get edit_company_settings_path
    assert_response :forbidden
  end
end
