require "test_helper"

class Demo::CommercialTest < ActiveSupport::TestCase
  setup do
    Demo::Commercial::LOCALITY_IDS.each_with_index do |georef_id, index|
      Locality.create!(georef_id: georef_id, province_code: "AR-B", province_name: "Buenos Aires",
        department_name: "Zona Sur", name: "Localidad #{index}",
        latitude: -34.75 - index * 0.01, longitude: -58.4 + index * 0.01)
    end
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
    assert_equal 5, Locality.count
  end
end
