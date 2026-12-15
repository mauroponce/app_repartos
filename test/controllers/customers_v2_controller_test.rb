require "test_helper"

class CustomersV2ControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  test "client directory is tenant scoped and opens the approved native drawer" do
    get customers_path
    assert_response :success
    assert_select "#head h1", text: "Clientes"
    assert_select "#directory .dirRow", count: 2
    assert_select "#directory .dirIdentity strong", text: customers(:one).name
    assert_select "#directory .dirIdentity strong", text: customers(:other_company).name, count: 0
    get customers_path, headers: { "Accept" => "text/vnd.turbo-stream.html" }
    assert_response :success
    assert_equal "text/html", response.media_type
    get new_customer_path
    assert_response :success
    assert_select "dialog#modal.drawer[data-v2-auto-open] form#clientForm"
    assert_select "#clientForm .modbody > .field:first-of-type #cName"
    assert_select "#clientForm select#kindC option", count: 2
    assert_select "#clientForm select#kindC option[value=fixed]", count: 0
    assert_select "#clientForm #mini[data-v2-customer-map]"
    assert_select "#clientForm #daysBlock #weekdayRow button", count: 7
  end

  test "new recurring customer saves independent days without physical occurrences" do
    company = companies(:one)
    before = [ company.delivery_orders.count, company.delivery_runs.count, company.visits.count ]
    assert_difference -> { company.customers.count }, 1 do
      post customers_path, params: { customer: { name: "Comercio V2", address: "Belgrano 123", city: "Adrogué", status: "active" },
        weekly: { kind: "visit", changed: "1", days: { "1" => { selected: "1", mode: "morning" },
          "3" => { selected: "1", mode: "window", from: "09:00", to: "12:00" } } } }
    end
    assert_redirected_to customers_path
    customer = company.customers.find_by!(name: "Comercio V2")
    assert_equal [ 1, 3 ], customer.delivery_schedules.active.order(:weekday).pluck(:weekday)
    assert_equal before, [ company.delivery_orders.count, company.delivery_runs.count, company.visits.count ]
  end

  test "changing a recurrent day preserves existing delivery merchandise" do
    company = companies(:one)
    customer = customers(:one)
    schedule = company.delivery_schedules.create!(customer: customer, weekday: 1,
      starts_on: company.local_date, group_key: SecureRandom.uuid, operation_kind: "pedido_semanal", package_count: 7)
    item = schedule.delivery_schedule_items.create!(company: company, description: "Pan", unit: "box", quantity: 7)
    patch customer_path(customer), params: { customer: { phone: "11112222" },
      weekly: { group_key: schedule.group_key, kind: "visit", changed: "1",
        days: { "1" => { selected: "1", mode: "preferred", at: "10:30" } } } }
    assert_redirected_to customers_path
    assert_equal "pedido_semanal", schedule.reload.operation_kind
    assert_equal 7, schedule.package_count
    assert_equal item.id, schedule.delivery_schedule_items.sole.id
    assert_equal "10:30", schedule.preferred_time.strftime("%H:%M")
  end

  test "validation errors retain the drawer and reject the removed fixed choice" do
    assert_no_difference "Customer.count" do
      post customers_path, params: { customer: { name: "Comercio inválido", address: "Mitre 123", city: "Adrogué" },
        weekly: { kind: "fixed", days: { "1" => { selected: "1", mode: "none" } } } }
    end
    assert_response :unprocessable_entity
    assert_select "dialog#modal[data-v2-auto-open] .bad[role=alert]"
    assert_select "#clientForm[action=?]", customers_path
    assert_select "#kindC option[value=fixed]", count: 0
  end

  test "loading an order from a client opens the native combobox drawer with day data" do
    get order_customer_path(customers(:one))
    assert_response :success
    assert_select "dialog#modal.drawer[data-v2-auto-open] form#orderForm"
    assert_select "#orderForm #chooser #combo #clientInput[role=combobox]"
    assert_select "#orderForm #cid[value=?]", customers(:one).id.to_s
    assert_select "#orderForm #oDate[type=date]"
    assert_select "#orderForm #workKind option", count: 2
    assert_select "#orderForm #nPacks[type=number]"
    get order_customer_path(customers(:inactive))
    assert_response :not_found
    get order_customer_path(customers(:other_company))
    assert_response :not_found
  end
end
