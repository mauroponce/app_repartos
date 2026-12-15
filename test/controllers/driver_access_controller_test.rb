require "test_helper"

class DriverAccessControllerTest < ActionDispatch::IntegrationTest
  test "an uncredentialed driver receives a short lived single use setup link" do
    driver = companies(:one).users.create!(name: "Conductor invitado", role: :driver,
      email_address: "conductor-invitado@example.test")
    assert_nil driver.password_digest

    assert_enqueued_with(job: ActionMailer::MailDeliveryJob) do
      post driver_access_requests_path, params: { email_address: " CONDUCTOR-INVITADO@example.test " }
    end
    assert_redirected_to new_driver_access_path
    message = DriverAccessMailer.with(driver: driver).invitation
    assert_equal [ driver.email_address ], message.to
    token = message.body.decoded[%r{/acceso-repartidor/([^\s?]+)}, 1]
    assert token
    assert_equal driver, User.find_by_token_for(:driver_access, token)
    get edit_driver_access_path(token: token)
    assert_response :success
    assert_select "form[action=?]", driver_access_path(token: token)

    patch driver_access_path(token: token), params: { driver: { password: "demasiado-corta", password_confirmation: "distinta" } }
    assert_response :unprocessable_entity
    assert_nil driver.reload.password_digest

    patch driver_access_path(token: token), params: { driver: { password: "Nueva-clave-segura-2026", password_confirmation: "Nueva-clave-segura-2026" } }
    assert_redirected_to repartidor_root_path
    assert_equal driver, User.authenticate_by(email_address: driver.email_address, password: "Nueva-clave-segura-2026")
    assert_equal driver, Session.last.user
    get edit_driver_access_path(token: token)
    assert_redirected_to new_driver_access_path
  end

  test "request response does not reveal accounts and changed credentials invalidate old links" do
    driver = users(:driver)
    token = driver.generate_token_for(:driver_access)
    assert_no_enqueued_jobs only: ActionMailer::MailDeliveryJob do
      post driver_access_requests_path, params: { email_address: "desconocido@example.test" }
    end
    assert_redirected_to new_driver_access_path
    driver.update!(email_address: "nuevo-correo@example.test")
    get edit_driver_access_path(token: token)
    assert_redirected_to new_driver_access_path
  end
end
