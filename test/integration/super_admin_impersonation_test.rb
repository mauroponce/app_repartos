require "test_helper"

class SuperAdminImpersonationTest < ActionDispatch::IntegrationTest
  setup do
    Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Banfield")
    @super_admin = User.create!(
      name: "Super Admin",
      email_address: "super@rutahoy.test",
      password: "Password123!",
      password_confirmation: "Password123!",
      role: "super_admin",
      active: true
    )

    @company = Company.create!(
      name: "Distribuidora Norte",
      province_name: "Buenos Aires",
      active: true
    )

    @admin = @company.users.create!(
      name: "Admin Norte",
      email_address: "admin@norte.test",
      password: "Password123!",
      password_confirmation: "Password123!",
      role: "admin",
      active: true
    )
  end

  test "companies index renders contextual menu with support reason" do
    sign_in_as(@super_admin)

    get super_admin_companies_path
    assert_response :success
    assert_includes response.body, 'aria-label="Acciones"'
    assert_includes response.body, "Editar"
    assert_includes response.body, "Suspender"
    assert_includes response.body, "Motivo de soporte"
  end

  test "super admin can impersonate a company admin, see banner, and return to super admin" do
    sign_in_as(@admin)
    post authorize_support_admin_settings_path
    assert @company.reload.support_allowed_until.future?
    delete session_path
    sign_in_as(@super_admin)

    post impersonate_super_admin_company_path(@company), params: { reason: "Diagnóstico de reparto" }
    assert_redirected_to admin_planning_path

    follow_redirect!
    assert_response :success
    assert_includes response.body, "Estás impersonando a"
    assert_includes response.body, @admin.email_address
    assert_includes response.body, "Regresar a Super Admin"

    patch admin_settings_path, params: { company: { name: "Distribuidora Norte Piloto" } }
    assert_redirected_to admin_settings_path
    access = SupportAccess.last
    assert_equal @super_admin.id, access.super_admin_id
    assert_equal @company.id, access.company_id
    assert_equal "Diagnóstico de reparto", access.reason
    assert access.support_actions.exists?(controller_action: "settings#update")

    delete impersonation_path
    assert_redirected_to super_admin_companies_path
    assert access.reload.ended_at

    follow_redirect!
    assert_response :success
    assert_not_includes response.body, "Estás impersonando a"
  end

  test "cannot impersonate a suspended company" do
    @company.update!(support_allowed_until: 1.hour.from_now, support_authorized_by: @admin)
    @company.update!(active: false)
    sign_in_as(@super_admin)

    post impersonate_super_admin_company_path(@company), params: { reason: "Diagnóstico de reparto" }
    assert_redirected_to super_admin_companies_path
    assert_equal "No podés impersonar una empresa suspendida.", flash[:alert]
  end

  test "cannot impersonate a company without an active admin" do
    @company.update!(support_allowed_until: 1.hour.from_now, support_authorized_by: @admin)
    @admin.update!(active: false)
    sign_in_as(@super_admin)

    post impersonate_super_admin_company_path(@company), params: { reason: "Diagnóstico de reparto" }
    assert_redirected_to super_admin_companies_path
    assert_equal "La empresa no tiene un administrador activo para impersonar.", flash[:alert]
  end

  test "support access requires client authorization and reason" do
    sign_in_as(@super_admin)
    post impersonate_super_admin_company_path(@company), params: { reason: "Diagnóstico" }
    assert_redirected_to super_admin_companies_path
    assert_equal 0, SupportAccess.count

    @company.update!(support_allowed_until: 1.hour.from_now, support_authorized_by: @admin)
    post impersonate_super_admin_company_path(@company), params: { reason: "" }
    assert_redirected_to super_admin_companies_path
    assert_equal 0, SupportAccess.count
  end

  private

  def sign_in_as(user)
    post session_path, params: { email_address: user.email_address, password: "Password123!" }
    assert_response :redirect
  end
end
