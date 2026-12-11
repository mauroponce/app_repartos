require "test_helper"
require "tempfile"
require_relative "../test_helpers/customer_import_test_helper"

class OperationImportBenchmarkTest < ActiveSupport::TestCase
  include CustomerImportTestHelper
  include ActiveJob::TestHelper

  [ 10_000, 30_000, 50_000 ].each do |row_count|
    test "full operation import #{row_count} rows" do
      skip "Set BENCHMARK_IMPORT=1 to run the full import benchmark" unless ENV["BENCHMARK_IMPORT"] == "1"
      company = companies(:one)
      groups = row_count / 50
      sql = 0
      provider_calls = { georef: 0, photon: 0 }
      metrics = { memory_before_kb: File.read("/proc/self/status")[/VmRSS:\s+(\d+)/, 1].to_i,
        heap_before_slots: GC.stat(:heap_live_slots) }
      subscriber = ActiveSupport::Notifications.subscribe("sql.active_record") do |*arguments|
        payload = arguments.last
        sql += 1 unless payload[:name].in?(%w[SCHEMA TRANSACTION]) || payload[:cached]
      end
      Tempfile.create([ "operation-benchmark", ".csv" ]) do |file|
        file.write(OperationImports::Reader::HEADERS.join(",") + "\n")
        groups.times do |index|
          50.times do |product|
            file.write(CSV.generate_line([ "Repartidor", "Cliente #{index % 100}", "pedido_puntual", "2026-11-20", "",
              "09:00", "10:00", "Burzaco", "Calle #{index % 100 + 100}", "Producto #{product}", "2", "", "PED-#{index}", "" ]))
          end
        end
        file.flush
        batch = company.operation_imports.create!(sha256: SecureRandom.hex(32))
        batch.source_file.attach(io: File.open(file.path), filename: "operation.csv", content_type: "text/csv")
        processor = OperationImports::Processor.new(batch)
        metrics[:read_seconds] = measure { processor.read }
        metrics[:analyze_seconds] = measure { processor.analyze_batch while batch.reload.state == "analyzing" }
        assert_equal groups, batch.groups.where(state: "ready").count
        batch.update!(state: "importing")
        metrics[:commit_seconds] = measure { processor.commit_batch while batch.reload.state == "importing" }
        assert_equal groups, batch.groups.where(state: "imported").count
        assert_equal row_count, company.delivery_order_items.where(delivery_order_id: company.delivery_orders.where.not(import_key: nil).select(:id)).count
        georef = Object.new
        georef.define_singleton_method(:search) do |address|
          provider_calls[:georef] += 1
          [ address.slice("street", "house_number", "city", "district", "province", "country").merge(
            "provider" => "georef", "latitude" => -34.8, "longitude" => -58.4,
            "precision" => "interpolated", "type" => "address") ]
        end
        photon = Object.new
        photon.define_singleton_method(:search) { |*| provider_calls[:photon] += 1; [] }
        stub_method(Geocoding::Georef, :new, ->(**) { georef }) do
          stub_method(Geocoding::Photon, :new, ->(**) { photon }) { perform_enqueued_jobs(only: GeocodeCustomerJob) }
        end
        assert_equal 100, provider_calls[:georef]
        assert_equal 0, provider_calls[:photon]
        metrics[:rows] = row_count
        metrics[:sql_queries] = sql
        metrics[:provider_calls] = provider_calls
        metrics[:rss_kb] = File.read("/proc/self/status")[/VmRSS:\s+(\d+)/, 1].to_i
        metrics[:peak_kb] = File.read("/proc/self/status")[/VmHWM:\s+(\d+)/, 1].to_i
        metrics[:heap_live_slots] = GC.stat(:heap_live_slots)
        puts "IMPORT_BENCHMARK #{JSON.generate(metrics)}"
      end
    ensure
      ActiveSupport::Notifications.unsubscribe(subscriber) if subscriber
    end
  end

  private

  def measure
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    yield
    (Process.clock_gettime(Process::CLOCK_MONOTONIC) - started).round(3)
  end
end
