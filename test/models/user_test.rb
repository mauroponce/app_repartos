require "test_helper"

class UserTest < ActiveSupport::TestCase
  test "downcases and strips email_address" do
    user = User.new(email_address: " DOWNCASED@EXAMPLE.COM ")
    assert_equal("downcased@example.com", user.email_address)
  end

  test "inactive drivers cannot receive new runs while existing runs remain editable" do
    driver = users(:driver)
    run = companies(:one).delivery_runs.create!(driver: driver, name: "Existente", scheduled_date: "2026-11-17")
    driver.update!(status: :inactive)
    assert run.reload.update(name: "Actualizado")
    new_run = companies(:one).delivery_runs.new(driver: driver, name: "Nuevo", scheduled_date: "2026-11-18")
    assert_not new_run.valid?
    assert_includes new_run.errors[:driver], "debe estar activo para asignarle un reparto"
  end

  test "an operational driver can exist without login credentials" do
    driver = companies(:one).users.create!(name: "Conductor sin acceso", role: :driver)
    assert_nil driver.email_address
    assert_nil driver.password_digest
    driver.update!(email_address: "sin-acceso@example.test")
    assert_nil User.authenticate_by(email_address: "sin-acceso@example.test", password: "cualquier-clave")
    admin = companies(:one).users.new(name: "Administrador sin acceso", role: :administrator)
    assert_not admin.valid?
    assert admin.errors[:email_address].any?
  end
end
