require "test_helper"

class PilotWorkflowBenchmarkTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  test "five routes sixty deliveries and one thousand customers" do
    skip "Set BENCHMARK_PILOT=1 to run" unless ENV["BENCHMARK_PILOT"] == "1"

    company = companies(:one)
    date = company.local_date
    now = Time.current
    customer_ids = Customer.insert_all!((1..1_000).map do |number|
      { company_id: company.id, name: "Piloto benchmark #{number}", address: "Calle #{number}", city: "Adrogué",
        latitude: -34.8 + number * 0.000001, longitude: -58.4 + number * 0.000001,
        created_at: now, updated_at: now }
    end, returning: %w[id]).rows.flatten
    drivers = 5.times.map do |number|
      company.users.create!(name: "Chofer benchmark #{number}", email_address: "pilot-bench-#{number}@example.test",
        role: :driver, password: "Repartos-test-2026")
    end
    runs = drivers.each_with_index.map do |driver, number|
      company.delivery_runs.create!(name: "Hoja benchmark #{number}", scheduled_date: date, driver: driver, status: :assigned)
    end
    visits = Visit.insert_all!(customer_ids.first(60).each_with_index.map do |customer_id, index|
      { company_id: company.id, delivery_run_id: runs[index % 5].id, customer_id: customer_id,
        position: index / 5 + 1, customer_name: "Piloto benchmark #{index + 1}",
        customer_address: "Calle #{index + 1}, Adrogué", created_at: now, updated_at: now }
    end, returning: %w[id customer_id]).rows
    orders = DeliveryOrder.insert_all!(visits.map do |visit_id, customer_id|
      { company_id: company.id, customer_id: customer_id, visit_id: visit_id, scheduled_date: date,
        customer_name: "Piloto benchmark", customer_address: "Calle, Adrogué", created_at: now, updated_at: now }
    end, returning: %w[id visit_id]).rows
    items = DeliveryOrderItem.insert_all!(orders.map do |order_id, _visit_id|
      { company_id: company.id, delivery_order_id: order_id, description: "Caja histórica", quantity: 2,
        unit: "box", created_at: now, updated_at: now }
    end, returning: %w[id delivery_order_id]).rows
    visit_by_order = orders.to_h
    DeliveryItem.insert_all!(items.map do |item_id, order_id|
      { company_id: company.id, visit_id: visit_by_order.fetch(order_id), delivery_order_item_id: item_id,
        description: "Caja histórica", planned_quantity: 2, unit: "box", created_at: now, updated_at: now }
    end)

    measure("operations_open") { get operations_path(date: date); assert_response :success }
    measure("planning_open") { get daily_planning_path(date: date); assert_response :success }
    measure("customer_search") do
      get autocomplete_customers_path, params: { q: "Piloto benchmark 900" }
      assert_response :success
    end
    measure("load_plan") { get load_plan_delivery_run_path(runs.first); assert_response :success }
    measure("visit_update_and_refresh") do
      visit = company.visits.find(visits.first.first)
      visit.delivery_items.first.update!(delivered_quantity: 2)
      visit.update!(status: :completed, confirmed_by: drivers.first, confirmed_at: Time.current)
      get operations_snapshot_path(date: date), headers: { "Accept" => "text/vnd.turbo-stream.html" }
      assert_response :success
    end
  end

  private

  def measure(name)
    queries = 0
    subscriber = ActiveSupport::Notifications.subscribe("sql.active_record") do |*arguments|
      payload = arguments.last
      queries += 1 unless payload[:name].in?(%w[SCHEMA TRANSACTION]) || payload[:cached]
    end
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    yield
    puts "PILOT_BENCHMARK #{JSON.generate(action: name, seconds: (Process.clock_gettime(Process::CLOCK_MONOTONIC) - started).round(3), sql_queries: queries)}"
  ensure
    ActiveSupport::Notifications.unsubscribe(subscriber) if subscriber
  end
end
