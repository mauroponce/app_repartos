require "test_helper"

class Demo::CommercialTest < ActiveSupport::TestCase
  setup do
    Demo::Commercial::LOCALITY_IDS.each_with_index do |georef_id, index|
      Locality.find_or_create_by!(georef_id: georef_id) do |locality|
        locality.assign_attributes(province_code: "AR-B", province_name: "Buenos Aires",
          department_name: "Zona Sur", name: "Localidad #{index}",
          latitude: -34.75 - index * 0.01, longitude: -58.4 + index * 0.01)
      end
    end
    @locality_count = Locality.count
  end

  test "prepara el escenario opcional y sólo reinicia la empresa demo confirmada" do
    other = Company.create!(name: "Empresa real", province_name: "Buenos Aires")
    company = Demo::Commercial.prepare!(admin_email: "admin@demo.rutahoy.test",
      admin_password: "clave-admin-separada", driver_password: "clave-chofer-separada")

    assert company.demo?
    assert_equal 5, company.vehicles.count
    assert_equal 5, company.drivers.count
    assert_equal 150, company.customers.count
    assert_equal 150, company.stops.count
    assert_equal 2, company.deliveries.for_date(Date.current).count
    assert_equal 1, company.deliveries.for_date(Date.current).distinct.count(:stop_id)
    assert_equal 5, company.delivery_routes.count
    assert_equal %w[completed draft in_progress published published], company.delivery_routes.pluck(:status).sort
    assert_empty company.delivery_routes.find_by!(status: "draft").publication_errors
    assert company.stops.where(status: "delivered").exists?
    assert company.stops.where(status: "not_delivered").exists?
    assert company.stops.where(status: "pending").exists?
    assert company.incidents.where(status: "open").exists?
    assert_equal 5, company.customer_imports.first.rows.count
    tomorrow = Date.current + 1
    Tempfile.create([ "demo_entregas", ".csv" ]) do |tempfile|
      Demo::DailyDeliveriesSample.generate!(company: company, date: tomorrow, path: tempfile.path)
      entries = File.open(tempfile.path, "rb") { |io| Imports::ParseDeliveries.new(io: io, filename: "demo.csv").call }
      assert_equal 150, entries.size
      delivery_import = company.delivery_imports.create!(uploaded_by: company.admins.first, filename: "demo.csv", total_rows: entries.size)
      entries.each { |entry| delivery_import.rows.create!(company: company, **entry) }
      Imports::ReviewDeliveries.new(batch: delivery_import).call
      assert_equal 148, delivery_import.rows.where(status: "ready").count
      assert_equal 1, delivery_import.rows.where(status: "invalid").count
      assert_equal 1, delivery_import.rows.where(status: "conflict").count
      wrong_customer = delivery_import.rows.find_by!(row_number: 150)
      wrong_customer.update!(data: wrong_customer.data.merge("customer_code" => "DEMO-C149"))
      repeated_code = delivery_import.rows.find_by!(row_number: 151)
      repeated_code.update!(data: repeated_code.data.merge("external_code" => "DEMO-#{tomorrow.strftime('%Y%m%d')}-E150"))
      assert_equal 150, Imports::ReviewDeliveries.new(batch: delivery_import).call.count { |row| row.status == "ready" }
      assert_equal 150, Imports::CommitDeliveries.new(batch: delivery_import).call[:created]
      assert_equal 150, company.deliveries.for_date(tomorrow).count
      assert_equal 5, Routing::ClusterPlanner.new(company: company, scheduled_date: tomorrow).call.size
    end
    import_result = Imports::CommitImport.new(company.customer_imports.first).call
    assert_equal 5, import_result.created_count
    assert_equal 155, company.customers.count

    assert_raises(ArgumentError) { Demo::Commercial.reset!(company_id: other.id, confirmation: "REINICIAR DEMO #{other.id}") }
    assert_raises(ArgumentError) { Demo::Commercial.reset!(company_id: company.id, confirmation: "incorrecta") }
    assert Company.exists?(company.id)
    assert Company.exists?(other.id)

    Demo::Commercial.reset!(company_id: company.id, confirmation: "REINICIAR DEMO #{company.id}")
    assert_not Company.exists?(company.id)
    assert Company.exists?(other.id)
    assert_equal @locality_count, Locality.count
  end

  test "prepara agua, conserva visitas y permite reiniciar sólo esa empresa demo" do
    real = Company.create!(name: "Distribuidora real", province_name: "Buenos Aires")
    company = Demo::Commercial.prepare!(profile: "water", admin_email: "agua@demo.rutahoy.test",
      admin_password: "clave-admin-separada", driver_password: "clave-chofer-separada")

    assert_equal Demo::Commercial::WATER_NAME, company.name
    assert_equal [ 3, 3, 90 ], [ company.vehicles.count, company.drivers.count, company.customers.count ]
    assert_equal %w[completed draft in_progress], company.delivery_routes.pluck(:status).sort
    assert_equal 90, company.stops.for_date(Date.current).count
    assert_equal 1, company.stops.for_date(Date.current + 1).count
    assert company.customers.where.not(usual_driver_id: nil).count == 90
    assert company.customer_schedules.where(interval_weeks: 2).exists?
    assert company.stops.where(status: "partially_delivered").exists?
    assert company.incidents.where(status: "open").exists?
    assert_empty company.delivery_routes.find_by!(status: "draft").publication_errors
    assert company.delivery_routes.find_by!(status: "in_progress").stops.where(status: "pending").exists?
    assert company.vehicles.all? { |vehicle| vehicle.capacity_weight_kg >= company.delivery_routes.find_by(vehicle: vehicle).total_weight_kg }

    retry_delivery = company.deliveries.find_by!(external_code: "DEMO-#{Date.current.strftime('%Y%m%d')}-RETRY")
    assert_equal 2, retry_delivery.delivery_attempts.count
    assert_equal Date.current + 1, retry_delivery.stop.scheduled_date
    assert_equal retry_delivery.attempted_stops.where(status: "rescheduled").first.amount_to_collect - 2_000,
      retry_delivery.stop.amount_to_collect

    Tempfile.create([ "agua_entregas", ".csv" ]) do |tempfile|
      Demo::DailyDeliveriesSample.generate!(company: company, date: Date.current + 1, path: tempfile.path)
      entries = File.open(tempfile.path, "rb") { |io| Imports::ParseDeliveries.new(io: io, filename: "agua.csv").call }
      assert_equal 90, entries.size
      assert entries.any? { |entry| entry[:data]["notes"].to_s.include?("envases") }
      assert entries.all? { |entry| entry[:data]["weight_kg"].to_i.positive? }
      batch = company.delivery_imports.create!(uploaded_by: company.admins.first, filename: "agua.csv", total_rows: entries.size)
      entries.each { |entry| batch.rows.create!(company: company, **entry) }
      Imports::ReviewDeliveries.new(batch: batch).call
      assert_equal [ 88, 1, 1 ], [ batch.rows.where(status: "ready").count,
        batch.rows.where(status: "invalid").count, batch.rows.where(status: "conflict").count ]
      batch.rows.find_by!(row_number: 90).update!(data: batch.rows.find_by!(row_number: 90).data.merge("customer_code" => "DEMO-C089"))
      batch.rows.find_by!(row_number: 91).update!(data: batch.rows.find_by!(row_number: 91).data.merge("external_code" => "DEMO-#{(Date.current + 1).strftime('%Y%m%d')}-E090"))
      Imports::ReviewDeliveries.new(batch: batch).call
      assert_equal 90, Imports::CommitDeliveries.new(batch: batch).call[:created]
      assert_equal 3, Routing::ClusterPlanner.new(company: company, scheduled_date: Date.current + 1).call.size
    end

    assert_raises(ArgumentError) { Demo::Commercial.prepare!(profile: "unknown", admin_email: "a@b.test", admin_password: "x", driver_password: "y") }
    assert_raises(ArgumentError) { Demo::Commercial.reset!(company_id: real.id, confirmation: "REINICIAR DEMO #{real.id}") }
    assert_raises(ArgumentError) { Demo::DailyDeliveriesSample.generate!(company: real, date: Date.current + 1, path: "/dev/null") }
    assert_raises(ArgumentError) { Demo::Commercial.reset!(company_id: company.id, confirmation: "incorrecta") }
    Demo::Commercial.reset!(company_id: company.id, confirmation: "REINICIAR DEMO #{company.id}")
    assert Company.exists?(real.id)
    assert_not Company.exists?(company.id)
  end
end
