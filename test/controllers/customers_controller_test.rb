require "test_helper"

class CustomersControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  test "weekly edits survive a validation error and phone edits leave schedules untouched" do
    company = companies(:one)
    customer = company.customers.create!(name: "Comercio de prueba", address: "Mitre 876", city: "Adrogué")
    duplicate = company.customers.create!(name: "Otro comercio", address: "Mitre 877", city: "Adrogué", external_code: "DUP-1")
    monday = company.local_date + ((8 - company.local_date.cwday) % 7).days
    schedule = company.delivery_schedules.create!(customer: customer, weekday: 1, starts_on: monday,
      group_key: SecureRandom.uuid, operation_kind: "visita_semanal")
    weekly = { changed: "1", group_key: schedule.group_key, kind: "visit",
      days: { "1" => { selected: "0", mode: "none" }, "4" => { selected: "1", mode: "preferred", at: "10:30" } } }
    patch customer_path(customer), params: { customer: { external_code: duplicate.external_code }, weekly: weekly }
    assert_response :unprocessable_entity
    assert_select "input[name='weekly[changed]'][value='1']"
    assert_equal [ 1 ], customer.delivery_schedules.active.pluck(:weekday)
    patch customer_path(customer), params: { customer: { external_code: "UNICO-2" }, weekly: weekly }
    assert_response :see_other
    assert_equal [ 4 ], customer.delivery_schedules.active.pluck(:weekday)
    thursday = customer.delivery_schedules.active.sole
    assert_equal "10:30", thursday.preferred_time.strftime("%H:%M")
    patch customer_path(customer), params: { customer: { phone: "1122334455" }, weekly: { changed: "0", group_key: schedule.group_key, kind: "order" } }
    assert_response :see_other
    assert_equal [ thursday.id ], customer.delivery_schedules.active.pluck(:id)
  end

  test "editing only phone keeps both weekly groups and their merchandise" do
    company = companies(:one)
    customer = customers(:one)
    monday = company.local_date + ((8 - company.local_date.cwday) % 7).days
    first = company.delivery_schedules.create!(customer: customer, weekday: 1, starts_on: monday,
      group_key: SecureRandom.uuid, operation_kind: "pedido_semanal")
    first.delivery_schedule_items.create!(company: company, description: "Agua", unit: "box", quantity: 3)
    second = company.delivery_schedules.create!(customer: customer, weekday: 2, starts_on: monday,
      group_key: SecureRandom.uuid, operation_kind: "pedido_semanal")
    second.delivery_schedule_items.create!(company: company, description: "Gaseosa", unit: "box", quantity: 5)
    before = company.delivery_schedules.where(id: [ first.id, second.id ]).map { |row| [ row.id, row.group_key, row.delivery_schedule_items.pluck(:id, :description, :quantity) ] }

    patch customer_path(customer), params: { customer: { phone: "1122334455" }, weekly: { changed: "0", group_key: first.group_key, kind: "order" } }
    assert_response :see_other
    assert_equal "1122334455", customer.reload.phone
    assert_equal before, company.delivery_schedules.where(id: [ first.id, second.id ]).map { |row| [ row.id, row.group_key, row.delivery_schedule_items.pluck(:id, :description, :quantity) ] }
    assert first.reload.active?
    assert second.reload.active?
    get edit_customer_path(customer, weekly_group: second.group_key)
    assert_response :success
    assert_select "nav[aria-label='Grupos semanales del cliente'] a[href*='#{first.group_key}']"
    assert_select "nav[aria-label='Grupos semanales del cliente'] a[href*='#{second.group_key}']"
    assert_select "input[name='weekly[group_key]'][value='#{second.group_key}']"
  end

  test "all customer endpoints require authentication" do
    sign_out
    [ customers_path, autocomplete_customers_path, new_customer_path, customer_path(customers(:one)), edit_customer_path(customers(:one)) ].each do |path|
      get path
      assert_redirected_to new_session_path
    end
    assert_no_difference "Customer.count" do
      post customers_path, params: { customer: valid_attributes }
    end
    assert_redirected_to new_session_path
    patch customer_path(customers(:one)), params: { customer: { name: "Sin permiso" } }
    assert_redirected_to new_session_path
    assert_not_equal "Sin permiso", customers(:one).reload.name
  end

  test "directory and metrics are scoped to the current company" do
    get customers_path
    assert_response :success
    assert_select ".customer-row", count: 1
    assert_select "select[name=status] option[selected][value=active]", text: "Activos"
    assert_select ".filters input[type=submit]", count: 0
    assert_select "form[data-turbo-frame=directory]"
    assert_select ".directory-name", text: customers(:one).name
    assert_select ".directory-name", text: customers(:other_company).name, count: 0
    assert_select ".directory-count", text: "1 cliente"
  end

  test "an unfiltered Turbo request returns HTML for a successful form redirect" do
    get customers_path, headers: { "Accept" => "text/vnd.turbo-stream.html" }
    assert_response :success
    assert_equal "text/html", response.media_type
    assert_select "turbo-frame#directory"
  end

  test "another company sees only its own directory" do
    sign_in_as users(:two)
    get customers_path
    assert_select ".customer-row", count: 1
    assert_select ".directory-name", text: customers(:other_company).name
    assert_select ".directory-name", text: customers(:one).name, count: 0
  end

  test "all statuses can be selected and filters render inside the results frame" do
    get customers_path, params: { status: "" }
    assert_select ".customer-row", count: 2
    get customers_path, params: { q: "Adrogué", status: "active" }, headers: { "Turbo-Frame" => "directory" }
    assert_response :success
    assert_select "turbo-frame#directory .customer-row", count: 1
  end

  test "search and status filters work together" do
    get customers_path, params: { q: "adroGUÉ", status: "active" }
    assert_response :success
    assert_select ".customer-row", count: 1
    assert_select ".directory-name", text: customers(:one).name
    get customers_path, params: { q: "Adrogué", status: "inactive" }
    assert_select ".customer-row", count: 0
    assert_select "h2", text: "No encontramos clientes"
  end

  test "wildcards in search are literal and cannot broaden the tenant scope" do
    get customers_path, params: { q: "%" }
    assert_response :success
    assert_select ".customer-row", count: 0
    get customers_path, params: { q: "' OR 1=1 --" }
    assert_response :success
    assert_select ".customer-row", count: 0
  end

  test "pagination bounds results and preserves filters" do
    26.times { |i| companies(:one).customers.create!(valid_attributes.merge(name: "Negocio #{i}")) }
    get customers_path, params: { q: "Negocio", status: "active" }
    assert_select ".customer-row", count: 25
    assert_select "turbo-frame#directory a[data-turbo-stream][href=?]", customers_path(q: "Negocio", status: "active", sort: "name", direction: "asc", page: 2), text: "Siguiente →"
    get customers_path, params: { q: "Negocio", status: "active", page: 2 }, headers: { "Accept" => "text/vnd.turbo-stream.html" }
    assert_equal "text/vnd.turbo-stream.html", response.media_type
    assert_select "turbo-stream[action=update][target=customers] template .customer-row", count: 1
    assert_select "turbo-stream[action=update][target=customer-empty]"
    assert_select "turbo-stream[action=update][target=customer-pagination] template a[data-turbo-stream][href=?]", customers_path(q: "Negocio", status: "active", sort: "name", direction: "asc", page: 1), text: "← Anterior"
  end

  test "table orders customers alphabetically in Spanish regardless of case" do
    customers(:one).update!(name: "zeta")
    customers(:inactive).update!(name: "alfa")
    companies(:one).customers.create!(valid_attributes.merge(name: "Beta"))
    companies(:one).customers.create!(valid_attributes.merge(name: "Álvaro"))
    companies(:one).customers.create!(valid_attributes.merge(name: "Ñandú"))
    get customers_path, params: { status: "" }
    assert_select ".directory-name" do |names|
      assert_equal [ "alfa", "Álvaro", "Beta", "Ñandú", "zeta" ], names.map(&:text)
    end
  end

  test "customer sorting preserves filters and rejects unknown columns" do
    get customers_path, params: { sort: "name", direction: "desc", status: "active" }
    assert_select ".directory-name", text: customers(:one).name
    assert_select "input[name=sort][value=name]"
    assert_select "input[name=direction][value=desc]"
    %w[name contact address phone status].each do |column|
      get customers_path, params: { sort: column, direction: "desc", status: "active" }
      assert_select ".directory-row", count: 1
      assert_select ".customer-row", count: 1
    end
    get customers_path, params: { sort: "name; DROP TABLE customers", direction: "desc" }
    assert_select ".directory-row", count: 1
  end

  test "autocomplete is bounded alphabetical and scoped to the authenticated company" do
    10.times { |i| companies(:one).customers.create!(valid_attributes.merge(name: "Negocio #{9 - i}")) }
    companies(:two).customers.create!(valid_attributes.merge(name: "Negocio ajeno"))
    get autocomplete_customers_path, params: { q: "negoCIO", company_id: companies(:two).id }
    assert_response :success
    assert_equal (0..7).map { |i| "Negocio #{i}" }, response.parsed_body.map { |match| match.fetch("name") }
    assert_equal %w[city contact name], response.parsed_body.first.keys.sort
    assert_includes response.headers["Cache-Control"], "no-store"

    sign_in_as users(:two)
    get autocomplete_customers_path, params: { q: "Negocio" }
    assert_equal [ "Negocio ajeno" ], response.parsed_body.map { |match| match.fetch("name") }
  end

  test "autocomplete searches contact and city while respecting status and literal wildcards" do
    [ "María", "adroGUÉ" ].each do |query|
      get autocomplete_customers_path, params: { q: query, status: "active" }
      assert_equal [ customers(:one).name ], response.parsed_body.map { |match| match.fetch("name") }
    end
    get autocomplete_customers_path, params: { q: "Adrogué", status: "inactive" }
    assert_empty response.parsed_body
    [ "", "   ", "%", "' OR 1=1 --" ].each do |query|
      get autocomplete_customers_path, params: { q: query }
      assert_response :success
      assert_empty response.parsed_body
    end
  end

  test "new customer form is available as a Turbo frame" do
    get new_customer_path, headers: { "Turbo-Frame" => "modal" }
    assert_response :success
    assert_select "turbo-frame#modal dialog"
    assert_select "input[name='customer[company_id]']", count: 0
    assert_select "input[name='customer[address]'][data-location-target~='query']"
    assert_select ".client-point [data-location-target=panel]:not([hidden])"
    assert_select "input[name='customer[status]'], select[name='customer[status]']", count: 0
    assert_select ".client-options details:not([open])", count: 2
    assert_select ".customer-weekdays button", count: 7
  end

  test "invalid extra data reopens its section and preserves the address" do
    post customers_path, params: { customer: valid_attributes.merge(latitude: "", longitude: "", email: "invalid") }
    assert_response :unprocessable_entity
    assert_select ".client-options details[open] input[name='customer[email]'][value=invalid]"
    assert_select "input[name='customer[address]'][value='Mitre 100']"
  end

  test "editing an inactive customer preserves status and clears old receiving hours" do
    customer = customers(:inactive)
    customer.update!(usual_preferred_time: "10:00")
    get edit_customer_path(customer), headers: { "Turbo-Frame" => "modal" }
    assert_response :success
    assert_select "select[name='customer[status]'] option[value=inactive][selected]"
    assert_select "select#customer-hours-choice option[value=preferred][selected]"

    patch customer_path(customer), params: { customer: {
      usual_preferred_time: "", usual_window_start: "11:00", usual_window_end: "12:00"
    } }
    assert_redirected_to customer_path(customer)
    customer.reload
    assert customer.inactive?
    assert_nil customer.usual_preferred_time
    assert_equal "11:00", customer.usual_window_start.strftime("%H:%M")
  end

  test "creates a customer in the authenticated company despite forged tenant attributes" do
    assert_difference "companies(:one).customers.count", 1 do
      assert_no_difference "companies(:two).customers.count" do
        post customers_path, params: { company_id: companies(:two).id, customer: valid_attributes.merge(company_id: companies(:two).id) }
      end
    end
    customer = companies(:one).customers.find_by!(name: "Nuevo Comercio")
    assert_redirected_to customer_path(customer, created: "1")
    follow_redirect!
    assert_select ".flash", text: "Cliente guardado."
    assert_select "h1", text: "Nuevo Comercio"
    assert_select "a[href=?]", daily_planning_path(date: companies(:one).local_date, quick_customer_id: customer.id)
  end

  test "customer form saves independent weekly time choices and reloads them" do
    weekly = { kind: "visit", days: {
      "3" => { selected: "1", mode: "morning" },
      "4" => { selected: "1", mode: "preferred", at: "10:30" },
      "5" => { selected: "1", mode: "window", from: "18:00", to: "20:00" }
    } }
    post customers_path, params: { customer: valid_attributes.merge(name: "Tres horarios"), weekly: weekly }
    customer = companies(:one).customers.find_by!(name: "Tres horarios")
    assert_redirected_to customer_path(customer, created: "1")
    assert_equal %w[morning preferred window], customer.delivery_schedules.order(:weekday).pluck(:time_preference)
    get edit_customer_path(customer), headers: { "Turbo-Frame" => "modal" }
    assert_select ".customer-weekdays button[aria-label=Miércoles][aria-pressed=true]"
    assert_select "select[name='weekly[days][4][mode]'] option[value=preferred][selected]"
    assert_select "input[name='weekly[days][5][from]'][value='18:00']"
  end

  test "invalid weekly window leaves no customer and retains the form" do
    assert_no_difference [ "Customer.count", "DeliverySchedule.count" ] do
      post customers_path, params: { customer: valid_attributes.merge(name: "Ventana inválida"),
        weekly: { kind: "visit", days: { "5" => { selected: "1", mode: "window", from: "20:00", to: "18:00" } } } }
    end
    assert_response :unprocessable_entity
    assert_select "[role=alert]", text: /inicio debe ser anterior/
    assert_select "input[name='customer[name]'][value='Ventana inválida']"
    assert_select ".customer-weekdays button[aria-label=Viernes][aria-pressed=true]"
  end

  test "conventional creation uses the same normalized duplicate detection as quick stop" do
    existing = customers(:one)
    assert_no_difference "Customer.count" do
      post customers_path, params: { customer: valid_attributes.merge(name: existing.name.upcase,
        address: " #{existing.address} ", city: existing.city, external_code: "") }
      assert_response :unprocessable_entity
      assert_select "[role=alert]", text: /cliente parecido/
      assert_select "a[href='#{customer_path(existing)}']", text: existing.name
    end
    assert_difference "Customer.count", 1 do
      post customers_path, params: { customer: valid_attributes.merge(name: customers(:other_company).name,
        address: customers(:other_company).address, city: customers(:other_company).city) }
      assert_redirected_to customer_path(companies(:one).customers.order(:id).last, created: "1")
    end
  end

  test "an inactive duplicate is linked while another commerce at the same address is allowed" do
    inactive = customers(:inactive)
    assert_no_difference "Customer.count" do
      post customers_path, params: { customer: valid_attributes.merge(
        name: inactive.name, address: inactive.address, city: inactive.city, latitude: "", longitude: ""
      ) }
      assert_response :unprocessable_entity
      assert_select "a[href='#{customer_path(inactive)}']", text: inactive.name
    end
    assert_difference "Customer.count", 1 do
      post customers_path, params: { customer: valid_attributes.merge(
        name: "Otro comercio", address: inactive.address, city: inactive.city, latitude: "", longitude: ""
      ) }
      assert_redirected_to customer_path(companies(:one).customers.order(:id).last, created: "1")
    end
  end

  test "invalid customer shows Spanish errors and preserves entered values" do
    assert_no_difference "Customer.count" do
      post customers_path, params: { customer: valid_attributes.merge(phone: "", email: "invalid") }
    end
    assert_response :unprocessable_entity
    assert_select "[role=alert]", text: /Email/
    assert_select "turbo-frame#modal", count: 1
    assert_select "input[name='customer[name]'][value='Nuevo Comercio']"
  end

  test "details cannot be read across companies even when requesting a Turbo frame" do
    get customer_path(customers(:other_company)), headers: { "Turbo-Frame" => "modal" }
    assert_response :not_found
    get customer_path(customers(:one)), headers: { "Turbo-Frame" => "modal" }
    assert_response :success
    assert_select "h1", text: customers(:one).name
  end

  test "supervisors can manage customers" do
    sign_in_as users(:supervisor)
    get customers_path
    assert_response :success
    post customers_path, params: { customer: valid_attributes }
    assert_redirected_to customer_path(companies(:one).customers.find_by!(name: "Nuevo Comercio"), created: "1")
  end

  test "drivers cannot read or create customers in the admin panel" do
    sign_in_as users(:driver)
    [ customers_path, autocomplete_customers_path, new_customer_path, customer_path(customers(:one)), edit_customer_path(customers(:one)) ].each do |path|
      get path
      assert_response :forbidden
    end
    assert_no_difference "Customer.count" do
      post customers_path, params: { customer: valid_attributes }
    end
    assert_response :forbidden
    patch customer_path(customers(:one)), params: { customer: { name: "Sin permiso" } }
    assert_response :forbidden
    assert_not_equal "Sin permiso", customers(:one).reload.name
  end

  test "customer names are escaped" do
    customers(:one).update!(name: "<script>alert('x')</script>")
    get customers_path
    assert_select ".customer-row script", count: 0
    assert_includes response.body, "&lt;script&gt;"
  end

  test "creates a customer with an address and no coordinates" do
    assert_no_difference "DeliveryOrder.count" do
      assert_difference "Customer.count", 1 do
        post customers_path, params: { customer: valid_attributes.except(:latitude, :longitude) }
      end
    end
    customer = companies(:one).customers.find_by!(name: "Nuevo Comercio")
    assert_redirected_to customer_path(customer, created: "1")
    assert_not customer.located?
    assert_equal "pending", customer.location_verification
    assert_not customer.routing_location?
    follow_redirect!
    assert_select ".flash", text: /Falta marcar el punto/
    assert_select "a", text: "Marcar ubicación"
    assert_select "a[href=?]", daily_planning_path(date: companies(:one).local_date, quick_customer_id: customer.id, quick_kind: "visit")
  end

  test "an unconfirmed coordinate pair cannot create a manual customer location" do
    post customers_path, params: { customer: valid_attributes.merge(name: "Sin punto confirmado", location_confirmed: "false") }
    assert_redirected_to customer_path(companies(:one).customers.find_by!(name: "Sin punto confirmado"), created: "1")
    customer = companies(:one).customers.find_by!(name: "Sin punto confirmado")
    assert_nil customer.latitude
    assert_nil customer.longitude
    assert_equal "pending", customer.location_verification
  end

  test "persists geographic coordinates and displays the saved map" do
    post customers_path, params: { customer: valid_attributes }
    customer = companies(:one).customers.find_by!(name: "Nuevo Comercio")
    assert_equal BigDecimal("-34.8003128"), customer.latitude
    assert_equal BigDecimal("-58.3370290"), customer.longitude
    get customer_path(customer)
    assert_select "[data-location-readonly-value=true][data-location-latitude-value]"
    assert_select "a[href=?]", edit_customer_path(customer)
  end

  test "edit loads saved coordinates and update preserves the tenant" do
    customer = customers(:one)
    get edit_customer_path(customer), headers: { "Turbo-Frame" => "modal" }
    assert_response :success
    assert_select "input[type=hidden][name='customer[latitude]'][value='-34.8003128']"
    assert_select "input[type=hidden][name='customer[longitude]']"
    assert_select "label[for=customer_latitude], label[for=customer_longitude]", count: 0
    assert_select "input[name='customer[company_id]']", count: 0
    patch customer_path(customer), params: { customer: { name: "Comercio editado", latitude: "-34.8012345", longitude: "-58.3412345", company_id: companies(:two).id } }
    assert_redirected_to customer_path(customer)
    assert_equal companies(:one), customer.reload.company
    assert_equal "Comercio editado", customer.name
    assert_equal BigDecimal("-34.8012345"), customer.latitude
    follow_redirect!
    assert_select ".flash", text: "Cliente actualizado correctamente."
  end

  test "address correction from planning returns to the same date" do
    customer = customers(:one)
    date = companies(:one).local_date + 1
    get edit_customer_path(customer, planning_date: date.iso8601)
    assert_response :success
    assert_select "form[action=?]", customer_path(customer, planning_date: date.iso8601)
    assert_select "a[href=?]", daily_planning_path(date: date)
    patch customer_path(customer, planning_date: date.iso8601), params: { customer: { address: customer.address } }
    assert_redirected_to daily_planning_path(date: date)
  end

  test "cannot edit or update another company's customer" do
    customer = customers(:other_company)
    get edit_customer_path(customer), headers: { "Turbo-Frame" => "modal" }
    assert_response :not_found
    patch customer_path(customer), params: { customer: valid_attributes }
    assert_response :not_found
    assert_equal "Comercio Privado Norte", customer.reload.name
  end

  test "editing address and city without confirming invalidates the old point" do
    customer = customers(:one)
    patch customer_path(customer), params: { customer: { address: "Otra calle 123", city: "Otra localidad", latitude: customer.latitude, longitude: customer.longitude } }
    assert_redirected_to customer_path(customer)
    customer.reload
    assert_equal "Otra calle 123", customer.address
    assert_equal "Otra localidad", customer.city
    assert_nil customer.latitude
    assert_nil customer.longitude
    assert_equal "pending", customer.location_verification
  end

  test "a customer without coordinates can be edited" do
    customer = customers(:inactive)
    patch customer_path(customer), params: { customer: { contact: "Nuevo contacto" } }
    assert_redirected_to customer_path(customer)
    assert_equal "Nuevo contacto", customer.reload.contact
    assert_not customer.located?
  end

  test "a confirmed point is retained when the address changes" do
    customer = customers(:one)
    patch customer_path(customer), params: { customer: { address: "Otra calle 123", latitude: customer.latitude, longitude: customer.longitude, location_confirmed: "true" } }
    assert_redirected_to customer_path(customer)
    assert customer.reload.located?
  end

  test "invalid coordinates are rejected and other entered values survive" do
    post customers_path, params: { customer: valid_attributes.merge(latitude: "91", longitude: "-181") }
    assert_response :unprocessable_entity
    assert_select "[role=alert]", text: /Latitud/
    assert_select "input[name='customer[name]'][value='Nuevo Comercio']"
    patch customer_path(customers(:one)), params: { customer: { name: "", latitude: "-34.8123456", longitude: "-58.4123456" } }
    assert_response :unprocessable_entity
    assert_select "input[name='customer[latitude]'][value='-34.8123456']"
    assert_select "turbo-frame#modal", count: 1
  end

  private

  def valid_attributes
    { name: "Nuevo Comercio", contact: "Ana", phone: "+54 11 5555-1234", email: "hola@nuevo.test", address: "Mitre 100", city: "Adrogué", status: "active", latitude: "-34.8003128", longitude: "-58.3370290", location_confirmed: "true" }
  end
end
