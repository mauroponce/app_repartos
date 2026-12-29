require "test_helper"
require_relative "../../db/migrate/20261229020000_flag_unverified_legacy_container_openings"

class ContainerLegacyMigrationTest < ActiveSupport::TestCase
  test "unbacked legacy zero and nonzero keep their values but lose unverified certainty" do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Legado envases")
    company = Company.create!(name: "Legado", province_name: "Buenos Aires", business_type: "water_delivery",
      water_price_20l: 1000, water_price_12l: 600)
    admin = company.users.create!(name: "Admin", email_address: "legacy-containers@test.com", password: "password123", role: "admin")
    type = company.returnable_container_types.find_by!(historical_key: "water_20l")
    zero = company.customers.create!(name: "Cero", street: "Mitre", locality: locality)
    positive = company.customers.create!(name: "Cinco", street: "Paz", locality: locality)
    unknown = company.customers.create!(name: "Desconocido", street: "Alsina", locality: locality)
    verified = company.customers.create!(name: "Verificado", street: "Roca", locality: locality)
    zero_balance = zero.customer_container_balances.create!(company: company, returnable_container_type: type,
      quantity: 0, opening_known: true, ledger_write: true)
    positive_balance = positive.customer_container_balances.create!(company: company, returnable_container_type: type,
      quantity: 5, opening_known: true, ledger_write: true)
    unknown_balance = unknown.customer_container_balances.create!(company: company, returnable_container_type: type,
      quantity: 0, opening_known: false, ledger_write: true)
    verified_balance = ContainerBalances::SetBalance.call(customer: verified, type: type, quantity: 0,
      actor: admin, reason: "Conteo real verificado")

    FlagUnverifiedLegacyContainerOpenings.new.suppress_messages { FlagUnverifiedLegacyContainerOpenings.new.backfill }

    assert_equal [ 0, false, true, true ], zero_balance.reload.attributes.values_at("quantity", "opening_known", "needs_review", "historical_unverified")
    assert_equal [ 5, false, true, true ], positive_balance.reload.attributes.values_at("quantity", "opening_known", "needs_review", "historical_unverified")
    assert_equal [ 0, false, false, false ], unknown_balance.reload.attributes.values_at("quantity", "opening_known", "needs_review", "historical_unverified")
    assert_equal [ 0, true, false, false ], verified_balance.reload.attributes.values_at("quantity", "opening_known", "needs_review", "historical_unverified")
  end
end
