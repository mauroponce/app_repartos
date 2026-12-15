require "test_helper"

class QuickStopsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @company = companies(:one)
    @date = @company.local_date + 1
    sign_in_as users(:one)
  end

  test "quick form stays in planner and creates a no merchandise visit in a draft" do
    get daily_planning_path(date: @date)
    assert_response :success
    assert_select "button", text: /Agregar parada/
    assert_select "dialog#orderModal.drawer form#orderForm #chooser #clientInput[role=combobox]"
    assert_difference [ "Customer.count", "DeliveryOrder.count", "DeliveryRun.count", "Visit.count" ], 1 do
      post quick_stops_path, params: { operation_id: SecureRandom.uuid, quick_stop: {
        customer: { name: "Kiosco Rápido", address: "Calle 321", city: "Adrogué" },
        operation_kind: "visit", scheduled_date: @date.iso8601, destination: "new" } }, as: :json
      assert_response :success
    end
    order = @company.delivery_orders.order(:id).last
    assert order.visit_kind?
    assert_empty order.delivery_order_items
    assert_equal order.visit.delivery_run.id, response.parsed_body.dig("result", "run_id")
  end

  test "search and create are tenant scoped and driver is forbidden" do
    get quick_stop_customers_path(q: customers(:other_company).name), as: :json
    assert_response :success
    assert_equal [], response.parsed_body
    get quick_stop_products_path(q: "Pan"), as: :json
    assert_response :success
    sign_in_as users(:driver)
    get quick_stop_customers_path(q: "Almacén"), as: :json
    assert_response :forbidden
    post quick_stops_path, params: { operation_id: SecureRandom.uuid, quick_stop: { operation_kind: "visit", scheduled_date: @date.iso8601, customer_id: customers(:one).id } }, as: :json
    assert_response :forbidden
  end

  test "blank customer search returns only a small active company sample" do
    get quick_stop_customers_path(q: ""), as: :json
    assert_response :success
    ids = response.parsed_body.map { |row| row.fetch("id") }
    assert_includes ids, customers(:one).id
    assert_not_includes ids, customers(:inactive).id
    assert_not_includes ids, customers(:other_company).id
    assert_operator ids.size, :<=, CustomerLookup::MAX_RESULTS
  end

  test "picker pages every active customer in stable Spanish order without private contact fields" do
    35.times do |index|
      @company.customers.create!(name: "Almacén #{index.to_s.rjust(2, '0')}", address: "Alsina #{index + 1}", city: "Banfield")
    end
    2.times { |index| @company.customers.create!(name: "Autoservicio del Barrio", address: "Alsina #{420 + index}", city: "Banfield") }
    get quick_stop_customers_path(picker: "1", q: "al", page: 1), as: :json
    assert_response :success
    body = response.parsed_body
    assert_equal 30, body.fetch("customers").size
    assert_equal 2, body.fetch("next_page")
    assert body.fetch("total") > 30
    get quick_stop_customers_path(picker: "1", q: "al", page: 2), as: :json
    assert_response :success
    rows = body.fetch("customers") + response.parsed_body.fetch("customers")
    assert_equal rows.size, rows.map { |row| row.fetch("id") }.uniq.size
    assert_equal rows.map { |row| row.fetch("id") }, CustomerLookup.scope(company: @company, query: "al", active_only: true).alphabetical.pluck(:id)
    assert rows.all? { |row| !row.key?("phone") }
    assert_not_includes rows.map { |row| row.fetch("id") }, customers(:inactive).id
    assert_not_includes rows.map { |row| row.fetch("id") }, customers(:other_company).id
  end

  test "a stale draft cannot receive a newly created obligation" do
    run = @company.delivery_runs.create!(name: "Borrador", scheduled_date: @date, status: :draft)
    initial = run.updated_at.iso8601(6)
    run.touch
    assert_no_difference [ "DeliveryOrder.count", "Visit.count" ] do
      post quick_stops_path, params: { operation_id: SecureRandom.uuid, quick_stop: { customer_id: customers(:one).id,
        operation_kind: "visit", scheduled_date: @date.iso8601, destination: run.id.to_s, run_revision: initial } }, as: :json
      assert_response :unprocessable_entity
    end
  end

  test "duplicate suggestions use normalized identity and never reveal another company" do
    customer = customers(:one)
    get quick_stop_duplicates_path, params: { name: customer.name.upcase, address: " #{customer.address} ", city: customer.city }, as: :json
    assert_response :success
    assert_equal [ customer.id ], response.parsed_body.map { |row| row.fetch("id") }
    get quick_stop_duplicates_path, params: { name: customers(:other_company).name, address: customers(:other_company).address,
      city: customers(:other_company).city }, as: :json
    assert_response :success
    assert_empty response.parsed_body
  end

  test "draft choices follow the selected date and stay inside the company" do
    today = @company.delivery_runs.create!(name: "Hoy", scheduled_date: @company.local_date, status: :draft)
    tomorrow = @company.delivery_runs.create!(name: "Mañana", scheduled_date: @date, status: :draft)
    companies(:two).delivery_runs.create!(name: "Privada", scheduled_date: @date, status: :draft)
    get quick_stop_drafts_path(date: @date.iso8601), as: :json
    assert_response :success
    assert_includes response.parsed_body.map { |row| row.fetch("id") }, tomorrow.id
    assert_not_includes response.parsed_body.map { |row| row.fetch("id") }, today.id
    assert_not_includes response.parsed_body.map { |row| row.fetch("name") }, "Privada"
  end

  test "inactive customer is visible as inactive but cannot receive a quick stop" do
    customer = customers(:inactive)
    get quick_stop_customers_path(q: customer.name), as: :json
    assert_response :success
    assert_equal false, response.parsed_body.first.fetch("active")
    assert_no_difference "DeliveryOrder.count" do
      post quick_stops_path, params: { operation_id: SecureRandom.uuid, quick_stop: {
        customer_id: customer.id, operation_kind: "visit", scheduled_date: @date.iso8601 } }, as: :json
      assert_response :unprocessable_entity
      assert_match(/inactivo/, response.parsed_body.fetch("error"))
    end
  end

  test "customers directory opens its v2 order drawer and day lookup stays tenant scoped" do
    get customers_path
    assert_response :success
    assert_select "#directory .dirRow a[href=?]", order_customer_path(customers(:one)), text: /Cargar pedido/
    get order_customer_path(customers(:one))
    assert_response :success
    assert_select "dialog#modal.drawer form#orderForm #chooser #clientInput[role=combobox]"

    get quick_stop_day_path(customer_id: customers(:one).id, date: @date.iso8601), as: :json
    assert_response :success
    assert_includes %w[new scheduled existing assigned multiple cancelled], response.parsed_body.fetch("state")
    get quick_stop_day_path(customer_id: customers(:other_company).id, date: @date.iso8601), as: :json
    assert_response :not_found
  end

  test "customers quick panel updates only the editable order of that date" do
    customer = @company.customers.create!(name: "Pedido puntual", address: "Mitre 123", city: "Adrogué")
    order = @company.delivery_orders.create!(customer: customer, scheduled_date: @date, operation_kind: "visit", load_units: 0)
    get quick_stop_day_path(customer_id: customer.id, date: @date.iso8601), as: :json
    assert_response :success
    assert_equal "existing", response.parsed_body.fetch("state")
    assert_no_difference "DeliveryOrder.count" do
      post quick_stops_path, params: { operation_id: SecureRandom.uuid, quick_stop: {
        source: "customers", customer_id: customer.id, scheduled_date: @date.iso8601, operation_kind: "delivery",
        existing_order_id: order.id, existing_revision: response.parsed_body.fetch("revision"), existing_items_revision: response.parsed_body.fetch("items_revision"), time_preference: "preferred", preferred_time: "10:30",
        items: [ { description: "Agua mineral", quantity: "2", unit: "box" } ] } }, as: :json
      assert_response :success
    end
    assert_equal true, response.parsed_body.dig("result", "updated")
    order.reload
    assert order.delivery_kind?
    assert_equal "10:30", order.preferred_time.strftime("%H:%M")
    assert_equal [ "Agua mineral" ], order.delivery_order_items.pluck(:description)
  end

  test "v2 customer order records physical packages separately from merchandise units and is idempotent" do
    @company.update!(vehicles_enabled: true, capacity_control_enabled: true)
    customer = @company.customers.create!(name: "Cliente de paquete físico", address: "Alsina 994", city: "Adrogué")
    operation = SecureRandom.uuid
    payload = { operation_id: operation, quick_stop: { source: "customers", customer_id: customer.id,
      scheduled_date: @date.iso8601, operation_kind: "delivery", package_count: "9",
      items: [ { product_id: products(:bread).id, description: "Pan lactal", quantity: "3", unit: "box" } ] } }
    assert_no_difference "DeliveryRun.count" do
      assert_difference "DeliveryOrder.count", 1 do
        post quick_stops_path, params: payload, as: :json
        assert_response :success
      end
    end
    order = @company.delivery_orders.find(response.parsed_body.dig("result", "order_id"))
    assert_equal 9, order.package_count
    assert_equal "box", order.delivery_order_items.sole.unit
    assert_equal 3, order.delivery_order_items.sole.quantity
    assert_nil order.visit_id
    assert_no_difference "DeliveryOrder.count" do
      post quick_stops_path, params: payload, as: :json
      assert_response :success
    end
    assert_equal order.id, response.parsed_body.dig("result", "order_id")
    post quick_stops_path, params: { operation_id: SecureRandom.uuid,
      quick_stop: payload.fetch(:quick_stop).merge(scheduled_date: (@date + 1).iso8601, package_count: "") }, as: :json
    assert_response :unprocessable_entity
    assert_match(/paquetes físicos/, response.parsed_body.fetch("error"))
  end

  test "customers quick panel rejects a stale daily order without changing it" do
    customer = @company.customers.create!(name: "Pedido concurrente", address: "Mitre 124", city: "Adrogué")
    order = @company.delivery_orders.create!(customer: customer, scheduled_date: @date, operation_kind: "visit", load_units: 0)
    stale = order.updated_at.iso8601(6)
    order.touch
    post quick_stops_path, params: { operation_id: SecureRandom.uuid, quick_stop: {
      source: "customers", customer_id: customer.id, scheduled_date: @date.iso8601, operation_kind: "visit",
      existing_order_id: order.id, existing_revision: stale } }, as: :json
    assert_response :unprocessable_entity
    assert_match(/cambió/, response.parsed_body.fetch("error"))
    assert order.reload.visit_kind?
  end

  test "customers quick panel does not recreate a cancelled daily stop" do
    customer = @company.customers.create!(name: "Pedido cancelado", address: "Mitre 125", city: "Adrogué")
    @company.delivery_orders.create!(customer: customer, scheduled_date: @date, operation_kind: "visit", load_units: 0, status: :cancelled)
    get quick_stop_day_path(customer_id: customer.id, date: @date.iso8601), as: :json
    assert_response :success
    assert_equal "cancelled", response.parsed_body.fetch("state")
    assert_no_difference "DeliveryOrder.count" do
      post quick_stops_path, params: { operation_id: SecureRandom.uuid, quick_stop: {
        source: "customers", customer_id: customer.id, scheduled_date: @date.iso8601, operation_kind: "visit" } }, as: :json
      assert_response :unprocessable_entity
    end
  end
end
