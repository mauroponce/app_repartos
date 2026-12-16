require "test_helper"

class StopsAndCustomersSecurityTest < ActionDispatch::IntegrationTest
  test "request_authentication stores return_to_after_authenticating only for HTML GET requests" do
    get admin_customers_path(format: :json)
    assert_response :unauthorized
    assert_nil session[:return_to_after_authenticating]

    get admin_customers_path
    assert_redirected_to login_path
    assert_equal admin_customers_url, session[:return_to_after_authenticating]
  end
end
