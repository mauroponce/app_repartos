require "test_helper"

class OperationsBenchmarkTest < ActiveSupport::TestCase
  [ [ 3, 60 ], [ 5, 60 ], [ 5, 100 ], [ 5, 150 ], [ 10, 300 ], [ 15, 500 ] ].each do |drivers, stops|
    test "operations snapshot and map with #{drivers} drivers and #{stops} weekly stops" do
      skip "Set BENCHMARK_OPERATIONS=1 to run" unless ENV["BENCHMARK_OPERATIONS"] == "1"
      company = companies(:one)
      date = company.local_date
      now = Time.current
      customers = Customer.insert_all!((0...stops).map do |index|
        { company_id: company.id, name: "Benchmark #{index}", address: "Calle #{index}", city: "Adrogué",
          latitude: -34.8 + index * 0.00001, longitude: -58.4 + index * 0.00001,
          created_at: now, updated_at: now }
      end, returning: %w[id]).rows.flatten
      users = drivers.times.map do |index|
        company.users.create!(name: "Bench #{index}", email_address: "bench-#{stops}-#{index}@example.test",
          role: :driver, password: "Repartos-test-2026")
      end
      runs = users.map.with_index do |driver, index|
        company.delivery_runs.create!(name: "Benchmark ruta #{index}", scheduled_date: date, driver: driver, status: :assigned)
      end
      visits = Visit.insert_all!(customers.each_with_index.map do |customer_id, index|
        { company_id: company.id, delivery_run_id: runs[index % drivers].id, customer_id: customer_id,
          position: index / drivers + 1, customer_name: "Benchmark #{index}", customer_address: "Calle #{index}, Adrogué",
          created_at: now, updated_at: now }
      end, returning: %w[id customer_id]).rows
      names = customers.each_with_index.to_h { |id, index| [ id, index ] }
      orders = DeliveryOrder.insert_all!(visits.map do |visit_id, customer_id|
        index = names.fetch(customer_id)
        { company_id: company.id, customer_id: customer_id, visit_id: visit_id, scheduled_date: date,
          customer_name: "Benchmark #{index}", customer_address: "Calle #{index}, Adrogué",
          created_at: now, updated_at: now }
      end, returning: %w[id visit_id]).rows
      items = DeliveryOrderItem.insert_all!(orders.map do |order_id, _visit_id|
        { company_id: company.id, delivery_order_id: order_id, description: "Caja", quantity: 1, unit: "box",
          created_at: now, updated_at: now }
      end, returning: %w[id delivery_order_id]).rows
      visits_by_order = orders.to_h
      DeliveryItem.insert_all!(items.map do |item_id, order_id|
        { company_id: company.id, visit_id: visits_by_order.fetch(order_id), delivery_order_item_id: item_id,
          description: "Caja", planned_quantity: 1, unit: "box", created_at: now, updated_at: now }
      end)

      queries = 0
      subscriber = ActiveSupport::Notifications.subscribe("sql.active_record") do |*arguments|
        payload = arguments.last
        queries += 1 unless payload[:name].in?(%w[SCHEMA TRANSACTION]) || payload[:cached]
      end
      memory_before = rss_kb
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      snapshot = OperationsSnapshot.new(company: company)
      payload = OperationsMapData.new(snapshot: snapshot).as_json
      elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
      assert_equal drivers, payload[:runs].size
      assert_equal stops, payload[:runs].sum { |run| run[:stops].size }
      assert_equal stops, snapshot.orders.size
      puts "OPERATIONS_BENCHMARK #{JSON.generate(drivers: drivers, stops: stops, seconds: elapsed.round(3), sql_queries: queries,
        rss_before_kb: memory_before, rss_after_kb: rss_kb, payload_bytes: payload.to_json.bytesize)}"
    ensure
      ActiveSupport::Notifications.unsubscribe(subscriber) if subscriber
    end
  end

  private

  def rss_kb
    File.read("/proc/self/status")[/VmRSS:\s+(\d+)/, 1].to_i
  end
end
