require "test_helper"

class ContainerBalances::InsightsTest < ActiveSupport::TestCase
  test "counts only confirmed positive quantities and keeps unknown customers separate" do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Envases informe")
    company = Company.create!(name: "Informe envases", province_name: "Buenos Aires", business_type: "water_delivery",
      water_price_20l: 1000, water_price_12l: 600)
    admin = company.users.create!(name: "Admin", email_address: "envases-informe@test.com", password: "password123", role: "admin")
    known_customer = company.customers.create!(name: "Con envases", street: "Mitre", locality: locality)
    unknown_customer = company.customers.create!(name: "Sin apertura", street: "Alsina", locality: locality)
    missing_customer = company.customers.create!(name: "Sin registro", street: "Paz", locality: locality)
    type = company.returnable_container_types.find_by!(historical_key: "water_20l")
    ContainerBalances::SetBalance.call(customer: known_customer, type: type, quantity: 3,
      actor: admin, reason: "Conteo inicial verificado")
    other_type = company.returnable_container_types.find_by!(historical_key: "water_12l")
    ContainerBalances::SetBalance.call(customer: known_customer, type: other_type, quantity: 0,
      actor: admin, reason: "Conteo inicial verificado")
    unknown_customer.customer_container_balances.create!(company: company, returnable_container_type: type,
      quantity: 5, opening_known: false, ledger_write: true)
    known_customer.update!(active: false)

    insights = ContainerBalances::Insights.new(company: company, from: Date.current, to: Date.current)
    result = insights.call
    assert_equal 3, result[:per_type].find { |item| item[:id] == type.id }[:quantity]
    assert_equal 1, result[:known_customers]
    assert_equal 2, result[:unknown_customers]
    assert_equal 1, result[:recover_customers]
    assert_equal [ known_customer.id ], insights.scope_for("recover").pluck(:id)
    assert_equal [ unknown_customer.id, missing_customer.id ], insights.scope_for("unknown").order(:id).pluck(:id)
  end

  test "period increase uses each confirmed type and recovery ignores commercial status" do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Envases períodos")
    company = Company.create!(name: "Períodos envases", province_name: "Buenos Aires", business_type: "water_delivery",
      water_price_20l: 1000, water_price_12l: 600)
    admin = company.users.create!(name: "Admin", email_address: "envases-periodos@test.com", password: "password123", role: "admin")
    customer = company.customers.create!(name: "Cliente", street: "Mitre", locality: locality)
    first = company.returnable_container_types.find_by!(historical_key: "water_20l")
    second = company.returnable_container_types.find_by!(historical_key: "water_12l")
    date = Time.current.in_time_zone(company.time_zone).to_date
    travel_to 1.day.ago do
      [ first, second ].each do |type|
        ContainerBalances::SetBalance.call(customer: customer, type: type, quantity: 2,
          actor: admin, reason: "Conteo inicial comprobado")
      end
    end
    stop = company.stops.create!(customer: customer, scheduled_date: date)
    ContainerBalances::ApplyCorrection.call(stop: stop, actor: admin,
      deltas: { first.id => 2, second.id => 2 }, reason: "Corrección de visita actual")
    report = ContainerBalances::Insights.new(company: company, from: date, to: date.end_of_month)
    assert_equal 0, report.call[:increase_customers]
    assert_empty report.scope_for("increase")
    ContainerBalances::ApplyCorrection.call(stop: stop, actor: admin,
      deltas: { first.id => 1 }, reason: "Corrección adicional actual")
    company.commercial_opportunities.create!(customer: customer, key: "descartada-envases",
      kind: "lapsed", status: "dismissed", source_signature: "historica",
      explanation: "Descartada", suggested_action: "Consultar", generated_at: Time.current)
    assert_equal 1, report.call[:increase_customers]
    assert_equal [ customer.id ], report.scope_for("increase").pluck(:id)
    assert_equal [ customer.id ], report.scope_for("increase", type_id: first.id).pluck(:id)
    assert_empty report.scope_for("increase", type_id: second.id)
    assert_equal 1, report.call[:recover_customers]
    assert_equal [ customer.id ], report.scope_for("recover").pluck(:id)
  end

  test "pending physical count is excluded from confirmed totals and remains in review" do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Envases por conciliar")
    company = Company.create!(name: "Por conciliar", province_name: "Buenos Aires", business_type: "water_delivery",
      water_price_20l: 1000, water_price_12l: 600)
    admin = company.users.create!(name: "Admin", email_address: "pending-insights@test.com", password: "password123", role: "admin")
    customer = company.customers.create!(name: "Cliente", street: "Paz", locality: locality)
    type = company.returnable_container_types.find_by!(historical_key: "water_20l")
    ContainerBalances::SetBalance.call(customer: customer, type: type, quantity: 5,
      actor: admin, reason: "Conteo físico inicial")
    stop = company.stops.create!(customer: customer, scheduled_date: Date.current)
    ContainerBalances::ApplyCorrection.call(stop: stop, actor: admin, deltas: { type.id => 1 },
      reason: "Entrega posterior al conteo")

    insights = ContainerBalances::Insights.new(company: company)
    assert_empty insights.call[:per_type]
    assert_equal 0, insights.call[:known_customers]
    assert_equal 1, insights.call[:review_customers]
    assert_equal 1, insights.call[:reconcile_customers]
    assert_empty insights.scope_for("known")
  end
end
