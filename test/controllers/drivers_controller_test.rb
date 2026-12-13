require "test_helper"

class DriversControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  test "imported profile requires an explicit audited link" do
    company = companies(:one)
    driver = users(:driver)
    profile = company.driver_profiles.create!(name: driver.name, name_key: "perfil planilla")
    other = company.driver_profiles.create!(name: driver.name, name_key: "perfil homonimo")
    get driver_path(driver)
    assert_response :success
    assert_select "#driver-profile-#{profile.id}"
    assert_select "#driver-profile-#{other.id}"
    assert_nil profile.reload.user_id

    assert_difference "DriverProfileLinkEvent.count", 1 do
      post link_profile_driver_path(driver), params: { profile_id: profile.id, profile_revision: profile.updated_at.iso8601(6) }
    end
    assert_redirected_to driver_path(driver)
    assert_equal driver.id, profile.reload.user_id
    assert_nil other.reload.user_id
    assert_equal users(:one), DriverProfileLinkEvent.last.actor

    assert_no_difference "DriverProfileLinkEvent.count" do
      post link_profile_driver_path(driver), params: { profile_id: other.id, profile_revision: other.updated_at.iso8601(6) }
    end
    assert_nil other.reload.user_id
  end

  test "profile link rejects stale, inactive, and foreign profiles" do
    company = companies(:one)
    driver = users(:driver)
    profile = company.driver_profiles.create!(name: "Importado", name_key: "importado")
    revision = profile.updated_at.iso8601(6)
    profile.update!(name: "Corregido")
    post link_profile_driver_path(driver), params: { profile_id: profile.id, profile_revision: revision }
    assert_nil profile.reload.user_id
    profile.update!(active: false)
    post link_profile_driver_path(driver), params: { profile_id: profile.id, profile_revision: profile.updated_at.iso8601(6) }
    assert_nil profile.reload.user_id
    foreign = companies(:two).driver_profiles.create!(name: "Ajeno", name_key: "ajeno")
    post link_profile_driver_path(driver), params: { profile_id: foreign.id, profile_revision: foreign.updated_at.iso8601(6) }
    assert_nil foreign.reload.user_id
    assert_equal 0, DriverProfileLinkEvent.count
  end

  test "directory only shows drivers from the current company and real counters" do
    get drivers_path
    assert_response :success
    assert_select ".driver-row", count: 1
    assert_select "select[name=status] option[selected][value=active]", text: "Activos"
    assert_select "form[data-turbo-frame=directory]"
    assert_select ".filters input[type=submit]", count: 0
    assert_select ".customer-name", text: users(:one).name, count: 0
    assert_select ".customer-name", text: users(:other_driver).name, count: 0
    assert_select ".heading p", text: /1 repartidor activo · 0 con reparto en curso · 1 inactivo/
    assert_select "a[href=?].nav-link.active", drivers_path, text: "Repartidores"
    assert_select "title", text: "Repartidores · RutaHoy"
    assert_select ".breadcrumb strong", text: "Repartidores"
    assert_select "h1", text: "Repartidores"
    assert_select "a[href=?]", new_driver_path
  end

  test "search by name email phone and escaped wildcards combines with status" do
    [ "Juan", "DRIVER@", "9876" ].each do |query|
      get drivers_path, params: { q: query, status: "active" }
      assert_select ".driver-row", count: 1
      assert_select ".customer-name", text: users(:driver).name
    end
    get drivers_path, params: { status: "inactive" }
    assert_select ".driver-row", count: 1
    assert_select ".customer-name", text: users(:inactive_driver).name
    get drivers_path, params: { q: "%" }
    assert_select ".driver-row", count: 0
    assert_select "h2", text: "No encontramos repartidores"
    get drivers_path, params: { status: "invalid" }
    assert_select ".driver-row", count: 2
  end

  test "directory has alphabetic pagination and preserves filters" do
    26.times do |index|
      companies(:one).users.create!(name: "Equipo #{index.to_s.rjust(2, '0')}", role: :driver, email_address: "equipo-#{index}@example.test", password: "Repartos-test-2026")
    end
    get drivers_path, params: { q: "Equipo", status: "active" }
    assert_select ".driver-row", count: 25
    assert_select ".customer-name" do |links|
      assert_equal (0...25).map { |index| "Equipo #{index.to_s.rjust(2, '0')}" }, links.map(&:text)
    end
    assert_select "turbo-frame#directory a[data-turbo-stream][href=?]", drivers_path(q: "Equipo", status: "active", sort: "name", direction: "asc", page: 2)
    get drivers_path, params: { q: "Equipo", status: "active", page: 999 }
    assert_select ".driver-row", count: 1
    assert_select ".customer-name", text: "Equipo 25"
    get drivers_path, params: { q: "Equipo", status: "active", page: 2 }, headers: { "Accept" => "text/vnd.turbo-stream.html" }
    assert_equal "text/vnd.turbo-stream.html", response.media_type
    assert_select "turbo-stream[action=update][target=drivers] template .driver-row", count: 1
    assert_select "turbo-stream[action=update][target=driver-empty]"
    assert_select "turbo-stream[action=update][target=driver-pagination] template a[data-turbo-stream][href=?]", drivers_path(q: "Equipo", status: "active", sort: "name", direction: "asc", page: 1), text: "← Anterior"
  end

  test "filtering and ordering update the directory frame within the company" do
    get drivers_path, params: { status: "" }
    assert_select ".driver-row", count: 2
    %w[name email phone runs status].each do |column|
      get drivers_path, params: { q: "Juan", status: "active", sort: column, direction: "desc" }, headers: { "Turbo-Frame" => "directory" }
      assert_response :success
      assert_select "turbo-frame#directory .driver-row", count: 1
      assert_select "th[aria-sort=descending]", count: 1
      assert_select ".customer-name", text: users(:other_driver).name, count: 0
    end
    get drivers_path, params: { sort: "invalid SQL", direction: "desc" }
    assert_select "th[aria-sort=descending]", text: /REPARTIDOR/
  end

  test "autocomplete stays within tenant role and status and does not expose credentials" do
    get autocomplete_drivers_path, params: { q: "Juan", status: "active" }
    assert_response :success
    assert_equal [ { "name" => "Juan Repartidor", "contact" => "driver@example.test", "city" => "+54 11 5555-9876" } ], response.parsed_body
    assert_includes response.headers["Cache-Control"], "no-store"
    [ "ajeno", "Lucía", "" ].each do |query|
      get autocomplete_drivers_path, params: { q: query }
      assert_equal [], response.parsed_body
    end
  end

  test "create fixes tenant and role and new driver is available for delivery assignment" do
    get new_driver_path, headers: { "Turbo-Frame" => "modal" }
    assert_response :success
    assert_select "turbo-frame#modal"
    assert_select "form[action=?]", drivers_path
    assert_select "input[name='driver[password]'][required]"
    assert_select "input[name='driver[password_confirmation]']", count: 0
    assert_select "select[name='driver[status]']", count: 0
    assert_select "input[name='driver[name]'][required][autofocus]"
    assert_select "input[name='driver[email_address]'][required]"
    assert_select "input[name='driver[phone]'][required]", count: 0
    assert_select "button[type=submit]", text: "Crear repartidor"
    assert_difference "User.count" do
      post drivers_path, params: { driver: valid_attributes.merge(company_id: companies(:two).id, role: "administrator") }
    end
    assert_redirected_to drivers_path
    driver = User.find_by!(email_address: valid_attributes[:email_address])
    assert driver.driver?
    assert driver.active?
    assert_equal companies(:one), driver.company
    assert_nil driver.phone
    assert driver.authenticate(valid_attributes[:password])
    assert_includes companies(:one).users.active.driver, driver
    assert_not_includes companies(:one).users.active.driver, users(:inactive_driver)
    follow_redirect!
    assert_response :success
    assert_select ".driver-created-notice h2", text: "Ya podés asignarle rutas a María Nueva."
    assert_select ".driver-created-notice[data-clipboard-value-value]" do |notice|
      message = notice.first["data-clipboard-value-value"]
      assert_includes message, "/repartidor"
      assert_includes message, "new-driver@example.test"
      assert_not_includes message, valid_attributes[:password]
    end
    assert_select ".flash", count: 0
    assert_no_match(/driver_created_id/, response.body)
    assert_no_match(/Repartos-test-2026/, response.body)
    get drivers_path
    assert_select ".driver-created-notice", count: 0
  end

  test "invalid creation returns errors and keeps safe input values" do
    [ { name: " " }, { email_address: "invalid" }, { email_address: users(:one).email_address.upcase }, { password: "short" }, { password_confirmation: "Different-password" }, { status: "invalid" }, { status: "inactive" } ].each do |invalid|
      assert_no_difference "User.count" do
        post drivers_path, params: { driver: valid_attributes.merge(invalid) }
      end
      assert_response :unprocessable_entity
      assert_select "turbo-frame#modal"
      assert_select "[role=alert]"
      assert_select "[role=alert][tabindex='-1']"
      assert_select "input[name='driver[password]'][value]", count: 0
      assert_select "input[name='driver[password_confirmation]']", count: 0
    end
  end

  test "explicit mismatched confirmation is rejected and points to the password field" do
    assert_no_difference "User.count" do
      post drivers_path, params: { driver: valid_attributes.merge(password_confirmation: "No-coincide-2026") }
    end
    assert_response :unprocessable_entity
    assert_select "#driver_password[aria-invalid=true][aria-describedby*='driver_password_error']"
    assert_select "#driver_password_error", text: "La confirmación de la contraseña no coincide."
    assert_select "#driver_password[value]", count: 0
  end

  test "duplicate email has generic error and only same-company inactive drivers get a review link" do
    [ [ users(:inactive_driver).email_address.upcase, true ],
      [ users(:driver).email_address, false ],
      [ users(:other_driver).email_address, false ],
      [ users(:one).email_address, false ] ].each do |email, review|
      assert_no_difference "User.count" do
        post drivers_path, params: { driver: valid_attributes.merge(email_address: email, name: "Otra persona", phone: "12345") }
      end
      assert_response :unprocessable_entity
      assert_select "#driver_email_address[value=?]", email
      assert_select "#driver_phone[value='12345']"
      assert_select "#driver_email_error", text: /Este email ya está en uso. Probá con otro/
      assert_select "a", text: "Revisar ficha", count: review ? 1 : 0
      assert_no_match(/#{Regexp.escape(users(:other_driver).name)}/, response.body)
    end
    assert users(:inactive_driver).reload.inactive?
  end

  test "creation notice stays visible when new driver is after the first page" do
    25.times do |index|
      companies(:one).users.create!(name: "Antes #{index}", role: :driver, email_address: "before-#{index}@example.test", password: "Repartos-test-2026")
    end
    post drivers_path, params: { driver: valid_attributes.merge(name: "Zzz Nueva") }
    follow_redirect!
    assert_select ".driver-created-notice h2", text: "Ya podés asignarle rutas a Zzz Nueva."
    assert_select ".driver-row .customer-name", text: "Zzz Nueva", count: 0
  end

  test "notice never resolves a driver from another company" do
    post drivers_path, params: { driver: valid_attributes }
    sign_in_as users(:two)
    follow_redirect!
    assert_select ".driver-created-notice", count: 0
    assert_no_match(/María Nueva/, response.body)
  end

  test "ephemeral notice id is never rendered on another page" do
    post drivers_path, params: { driver: valid_attributes }
    id = User.find_by!(email_address: valid_attributes[:email_address]).id
    get customers_path
    assert_response :success
    assert_no_match(/driver_created_id/, response.body)
    assert_select ".flash", text: id.to_s, count: 0
  end

  test "show and edit use modal and blank password preserves credentials" do
    driver = users(:driver)
    get driver_path(driver)
    assert_response :success
    assert_select "dialog.customer-dialog[data-modal-return-url-value=?]", drivers_path
    assert_select "a[href=?][data-turbo-frame=modal]", edit_driver_path(driver)
    assert_select "a", text: "Volver a repartidores"
    assert_select "h1", text: driver.name
    get edit_driver_path(driver)
    assert_response :success
    assert_select "select[name='driver[status]']"
    assert_select "details.driver-password-section:not([open])"
    digest = driver.password_digest
    patch driver_path(driver), params: { driver: { name: "Juan Actualizado", phone: "12345", password: "", password_confirmation: "", role: "administrator", company_id: companies(:two).id } }
    assert_redirected_to driver_path(driver)
    assert_equal "Juan Actualizado", driver.reload.name
    assert_equal digest, driver.password_digest
    assert driver.driver?
    assert_equal companies(:one), driver.company
    patch driver_path(driver), params: { driver: { name: "" } }
    assert_response :unprocessable_entity
    assert_select "[role=alert]"
    assert_equal "Juan Actualizado", driver.reload.name
  end

  test "password change revokes existing sessions" do
    driver = users(:driver)
    driver.sessions.create!
    patch driver_path(driver), params: { driver: { password: "New-password-2026", password_confirmation: "New-password-2026" } }
    assert_redirected_to driver_path(driver)
    assert driver.reload.authenticate("New-password-2026")
    assert_empty driver.sessions
  end

  test "deactivation revokes sessions preserves history and reactivation restores availability" do
    driver = users(:driver)
    run = companies(:one).delivery_runs.create!(driver: driver, name: "Histórico", scheduled_date: "2026-11-17", status: :assigned)
    driver.sessions.create!
    patch driver_path(driver), params: { driver: { status: "inactive" } }
    assert_redirected_to driver_path(driver)
    assert driver.reload.inactive?
    assert_empty driver.sessions
    assert_equal driver, run.reload.driver
    get driver_path(driver)
    assert_select "a[href=?]", delivery_run_path(run)
    get edit_delivery_run_path(run)
    assert_select "select[name='delivery_run[driver_id]']", count: 0
    assert_select ".hint", text: /Repartidor: #{Regexp.escape(driver.name)}/
    patch delivery_run_path(run), params: { run_revision: run.updated_at.iso8601(6), delivery_run: { name: "Histórico editado", driver_id: driver.id } }
    assert_redirected_to delivery_run_path(run)
    post delivery_runs_path, params: { delivery_run: { name: "Nuevo", scheduled_date: "2026-11-18", driver_id: driver.id } }
    assert_response :not_found
    patch driver_path(driver), params: { driver: { status: "active" } }
    assert driver.reload.active?
    assert_includes companies(:one).users.active.driver, driver
  end

  test "delete removes unassigned driver and sessions but protects delivery history" do
    driver = users(:driver)
    driver.sessions.create!
    assert_difference "User.count", -1 do
      delete driver_path(driver)
    end
    assert_redirected_to drivers_path
    assert_empty Session.where(user_id: driver.id)
    driver = users(:inactive_driver)
    driver.update!(status: :active)
    run = companies(:one).delivery_runs.create!(driver: driver, name: "Histórico", scheduled_date: "2026-11-17")
    assert_no_difference [ "User.count", "DeliveryRun.count" ] do
      delete driver_path(driver)
    end
    assert_redirected_to driver_path(driver)
    assert_match "repartos asociados", flash[:alert]
    assert_equal driver, run.reload.driver
  end

  test "other tenants administrators and supervisors cannot be addressed as drivers" do
    [ users(:other_driver), users(:one), users(:supervisor) ].each do |user|
      [ driver_path(user), edit_driver_path(user) ].each do |path|
        get path
        assert_response :not_found
      end
      patch driver_path(user), params: { driver: { name: "Robado" } }
      assert_response :not_found
      delete driver_path(user)
      assert_response :not_found
    end
  end

  test "supervisors can manage while drivers are forbidden and guests redirected" do
    sign_in_as users(:supervisor)
    get drivers_path
    assert_response :success
    sign_in_as users(:driver)
    [ drivers_path, autocomplete_drivers_path, new_driver_path, driver_path(users(:inactive_driver)), edit_driver_path(users(:inactive_driver)) ].each do |path|
      get path
      assert_response :forbidden
    end
    assert_no_difference "User.count" do
      post drivers_path, params: { driver: valid_attributes }
      assert_response :forbidden
      patch driver_path(users(:inactive_driver)), params: { driver: { status: "active" } }
      assert_response :forbidden
      delete driver_path(users(:inactive_driver))
      assert_response :forbidden
    end
    sign_out
    get drivers_path
    assert_redirected_to new_session_path
  end

  private

  def valid_attributes
    { name: "María Nueva", email_address: "new-driver@example.test", password: "Repartos-test-2026" }
  end
end
