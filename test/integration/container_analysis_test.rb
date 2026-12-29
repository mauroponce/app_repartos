require "test_helper"

class ContainerAnalysisTest < ActionDispatch::IntegrationTest
  test "daily weekly and monthly indicators match customer filters including future period ends" do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Analizar envases")
    company = Company.create!(name: "Analizar envases", province_name: "Buenos Aires", business_type: "water_delivery",
      water_price_20l: 1000, water_price_12l: 600)
    admin = company.users.create!(name: "Admin", email_address: "analysis-containers@test.com", password: "password123", role: "admin")
    customer = company.customers.create!(name: "Cliente de envases", street: "Mitre", locality: locality)
    type = company.returnable_container_types.find_by!(historical_key: "water_20l")
    today = Time.current.in_time_zone(company.time_zone).to_date
    travel_to 1.day.ago do
      ContainerBalances::SetBalance.call(customer: customer, type: type, quantity: 2,
        actor: admin, reason: "Conteo físico previo")
    end
    stop = company.stops.create!(customer: customer, scheduled_date: today)
    ContainerBalances::ApplyCorrection.call(stop: stop, actor: admin, deltas: { type.id => 3 },
      reason: "Corrección de visita actual")
    post session_path, params: { email_address: admin.email_address, password: "password123" }

    { "daily" => [ today, today ], "weekly" => [ today.beginning_of_week(:monday), today.end_of_week(:monday) ],
      "monthly" => [ today.beginning_of_month, today.end_of_month ] }.each do |kind, (from, to)|
      get admin_intelligent_reports_path(kind: kind, date: today.iso8601, section: "clients")
      assert_response :success
      report = company.intelligent_reports.find_by!(period_kind: kind, period_start: from)
      assert_equal 1, report.snapshot.dig("container_positions", "increase_customers")
      get admin_customers_path(containers: "increase", from: from.iso8601, to: to.iso8601)
      assert_response :success
      assert_includes response.body, "1 cliente"
      assert_includes response.body, customer.name
      assert_includes response.body, "Filtro aplicado: Aumento reciente"
      assert_includes response.body, "#{I18n.l(from, locale: :es)} al #{I18n.l(to, locale: :es)}"
      get admin_customers_path(format: :csv, containers: "increase", from: from.iso8601, to: to.iso8601)
      assert_response :not_found
    end
    get admin_customers_path(containers: "known", container_type_id: type.id)
    assert_response :success
    assert_includes response.body, "Filtro aplicado: Con envases registrados · #{type.name}"
  end
end
