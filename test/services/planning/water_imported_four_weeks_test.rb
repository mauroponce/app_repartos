require "test_helper"

class Planning::WaterImportedFourWeeksTest < ActiveSupport::TestCase
  test "planifica cuatro semanas desde el archivo V2 de 300 clientes sin duplicaciones" do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Banfield")
    company = Company.create!(name: "Importada", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 2000, water_price_12l: 1500)
    admin = company.users.create!(name: "Admin", email_address: "import-plan@test.local", role: "admin", password: "password123")
    3.times do |index|
      company.users.create!(name: "Repartidor #{index + 1}", email_address: "import-plan-#{index}@test.local", role: "driver", password: "password123")
    end
    path = Rails.root.join("test/fixtures/files/agua_v2_300.xlsx")
    parsed = File.open(path, "rb") { |file| Imports::ParseWaterWorkbookV2.new(io: file).call }
    approval = Imports::ApproveWaterWorkbookV2.new(company: company, parsed: parsed, actor: admin).call
    Imports::CommitWaterWorkbookV2.new(company: company, parsed: parsed, actor: admin, import_key: "plan-300", approval_reference: approval.reference).call
    assert_equal 300, company.customers.count
    schedules = company.customer_schedules.includes(:customer).to_a
    start_date = Date.current.next_occurring(:monday)
    28.times do |offset|
      date = start_date + offset
      expected = schedules.count { |schedule| schedule.occurs_on?(date) }
      materializer = Planning::MaterializeDayStops.new(company: company, scheduled_date: date)
      assert_equal expected, materializer.call
      assert_equal 0, materializer.call
      assert_equal expected, company.stops.for_date(date).count
      company.delivery_routes.for_date(date).each do |route|
        ordered = route.stops.ordered.to_a
        known = ordered.filter_map(&:water_usual_order)
        assert_equal known.sort, known
        assert ordered.all? { |stop| stop.water_usual_driver_id == route.driver_id }
      end
    end
    assert company.stops.joins(:stop_product_lines).where.not(stop_product_lines: { unit_price: nil }).exists?
    assert_empty StopProductLines::IntegrityAudit.call(company: company)[:mismatched]
    assert_equal locality.id, company.customers.first.locality_id
  end
end
