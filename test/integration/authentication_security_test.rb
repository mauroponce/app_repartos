require "test_helper"

class AuthenticationSecurityTest < ActionDispatch::IntegrationTest
  setup do
    @user = User.create!(name: "Super", email_address: "security-#{SecureRandom.hex(4)}@test.com",
      password: "Password123!", role: "super_admin")
  end

  test "locks repeated failed logins for fifteen minutes" do
    5.times do
      post session_path, params: { email_address: @user.email_address, password: "incorrecta" }
      assert_response :unprocessable_entity
    end
    post session_path, params: { email_address: @user.email_address, password: "Password123!" }
    assert_response :too_many_requests
    assert_includes response.body, "Demasiados intentos"
  end

  test "logout destroys the active server session" do
    post session_path, params: { email_address: @user.email_address, password: "Password123!" }
    assert_response :redirect
    assert_equal 1, @user.sessions.count
    delete session_path
    assert_equal 0, @user.sessions.count
    get super_admin_companies_path
    assert_redirected_to login_path
  end
end
