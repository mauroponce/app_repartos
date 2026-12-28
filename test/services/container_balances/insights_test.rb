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
end
