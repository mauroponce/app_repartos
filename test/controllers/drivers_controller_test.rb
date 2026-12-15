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

  test "v2 directory shows only active tenant drivers and real workdays" do
    get drivers_path
    assert_response :success
    assert_select "h1", text: "Conductores"
    assert_select "tr[data-v2-row]", count: 1
    assert_select "a[href=?]", edit_driver_path(users(:driver))
    assert_select "a[href=?]", new_driver_path
    assert_no_match(/#{Regexp.escape(users(:other_driver).name)}/, response.body)
    assert_no_match(/#{Regexp.escape(users(:inactive_driver).name)}/, response.body)
    assert_select "#totalShown", text: /1 conductor/
    assert_select "[data-v2-search]"
    assert_select "[data-v2-filter]"
  end

  test "directory remains available after adding several drivers without login credentials" do
    company = companies(:one)
    %w[Ana Bruno].each do |name|
      DriverSettings.save!(company: company, driver: company.users.new(role: :driver),
        attributes: { name: name, email_address: "" },
        work_days: { "2" => { enabled: true, start: "08:00", end: "17:00" },
          "6" => { enabled: true, start: "09:00", end: "13:00" } })
    end
    get drivers_path(date: "2026-12-15")
    assert_response :success
    assert_select "tr[data-v2-row]", count: 3
    get drivers_path, headers: { "Accept" => "text/vnd.turbo-stream.html, text/html" }
    assert_response :success
    assert_select "tr[data-v2-row]", count: 3
  end

  test "autocomplete stays within tenant role and status" do
    get autocomplete_drivers_path, params: { q: "Juan", status: "active" }
    assert_response :success
    assert_equal [ { "name" => "Juan Repartidor", "contact" => "driver@example.test", "city" => "+54 11 5555-9876" } ], response.parsed_body
    assert_includes response.headers["Cache-Control"], "no-store"
    [ "ajeno", "Lucía", "" ].each do |query|
      get autocomplete_drivers_path, params: { q: query }
      assert_equal [], response.parsed_body
    end
  end

  test "new driver uses v2 drawer and creates operational identity with five workdays" do
    get new_driver_path
    assert_response :success
    assert_select "dialog#modal.drawer.driverDrawer[data-v2-auto-open]"
    assert_select "form#driverForm[action=?]", drivers_path
    assert_select "input[name='driver[name]'][required]"
    assert_select "input[name='driver[email_address]']:not([required])"
    assert_select "input[name='driver[display_color]']", count: 10
    assert_select "input[name='driver[password]']", count: 0
    assert_select "[data-v2-work-day]", count: 7

    assert_difference({ "User.count" => 1, "DriverWorkPeriod.count" => 5 }) do
      post drivers_path, params: { driver: { name: "María Nueva", email_address: "new-driver@example.test", display_color: "#2362d4", role: "administrator", company_id: companies(:two).id } }
    end
    assert_redirected_to drivers_path
    driver = User.find_by!(email_address: "new-driver@example.test")
    assert driver.driver?
    assert driver.active?
    assert_equal companies(:one), driver.company
    assert_nil driver.password_digest
    assert_equal [ 1, 2, 3, 4, 5 ], driver.driver_work_periods.order(:weekday).pluck(:weekday)
    follow_redirect!
    assert_select "tr[data-v2-row]", count: 2
    assert_select "tr[data-v2-row]", text: /María Nueva/
  end

  test "driver created from planning returns to the selected date" do
    date = companies(:one).local_date + 1
    get new_driver_path(planning_date: date)
    assert_response :success
    assert_select "form#driverForm[action=?]", drivers_path(planning_date: date)
    assert_select "dialog#modal[data-v2-return-path=?]", daily_planning_path(date: date)

    post drivers_path(planning_date: date), params: { driver: { name: "Conductora de mañana" } }
    assert_redirected_to daily_planning_path(date: date)
    assert_equal "Conductora de mañana", companies(:one).users.driver.order(:id).last.name
  end

  test "invalid creation keeps editable values and does not create work periods" do
    [ { name: " " }, { email_address: "invalid" }, { email_address: users(:one).email_address.upcase }, { status: "inactive" } ].each do |invalid|
      assert_no_difference [ "User.count", "DriverWorkPeriod.count" ] do
        post drivers_path, params: { driver: { name: "María Nueva", email_address: "new-driver@example.test", phone: "12345" }.merge(invalid) }
      end
      assert_response :unprocessable_entity
      assert_select "dialog#modal[data-v2-auto-open]"
      assert_select "[role=alert]:not([hidden])"
      assert_select "input[name='driver[phone]'][value='12345']"
      assert_select "input[name='driver[password]']", count: 0
    end
  end

  test "editing saves hours and vehicle preference without changing credentials" do
    driver = users(:driver)
    vehicle = companies(:one).vehicles.create!(name: "Camioneta", package_capacity: 70)
    get edit_driver_path(driver)
    assert_response :success
    assert_select "dialog#modal.drawer.driverDrawer[data-v2-auto-open]"
    assert_select "select[name='driver[status]']"
    assert_select "select[name='driver[usual_vehicle_id]']", count: 0
    companies(:one).update!(vehicles_enabled: true)
    get edit_driver_path(driver)
    assert_select "select[name='driver[usual_vehicle_id]']"
    digest = driver.password_digest
    patch driver_path(driver), params: { driver: { name: "Juan Actualizado", usual_vehicle_id: vehicle.id, role: "administrator", company_id: companies(:two).id }, work_days: { "1" => { enabled: "1", start: "07:30", end: "16:00" }, "2" => { enabled: "0" } } }
    assert_redirected_to drivers_path
    assert_equal "Juan Actualizado", driver.reload.name
    assert_equal digest, driver.password_digest
    assert driver.driver?
    assert_equal companies(:one), driver.company
    assert_equal vehicle, driver.usual_vehicle
    assert_equal [ [ 1, 450, 960 ] ], driver.driver_work_periods.pluck(:weekday, :starts_at_minute, :ends_at_minute)
  end

  test "invalid workday and foreign vehicle cannot partially update driver" do
    driver = users(:driver)
    foreign = companies(:two).vehicles.create!(name: "Ajeno")
    [ { driver: { name: "Incorrecto", usual_vehicle_id: foreign.id } },
      { driver: { name: "Incorrecto" }, work_days: { "1" => { enabled: "1", start: "18:00", end: "08:00" } } } ].each do |payload|
      patch driver_path(driver), params: payload
      assert_response :unprocessable_entity
      assert_select "[role=alert]:not([hidden])"
      assert_equal "Juan Repartidor", driver.reload.name
      assert_nil driver.usual_vehicle_id
    end
  end

  test "deactivation revokes sessions and preserves route history" do
    driver = users(:driver)
    run = companies(:one).delivery_runs.create!(driver: driver, name: "Histórico", scheduled_date: "2026-11-17", status: :assigned)
    driver.sessions.create!
    patch driver_path(driver), params: { driver: { status: "inactive" } }
    assert_redirected_to drivers_path
    assert driver.reload.inactive?
    assert_empty driver.sessions
    assert_equal driver, run.reload.driver
    patch driver_path(driver), params: { driver: { status: "active" } }
    assert driver.reload.active?
  end

  test "password changes through existing endpoint revoke sessions" do
    driver = users(:driver)
    driver.sessions.create!
    patch driver_path(driver), params: { driver: { password: "New-password-2026", password_confirmation: "New-password-2026" } }
    assert_redirected_to drivers_path
    assert driver.reload.authenticate("New-password-2026")
    assert_empty driver.sessions
  end

  test "delete protects delivery history" do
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
    assert_equal driver, run.reload.driver
  end

  test "cross tenant and non-driver records cannot be addressed" do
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
      post drivers_path, params: { driver: { name: "Nuevo" } }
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
end
