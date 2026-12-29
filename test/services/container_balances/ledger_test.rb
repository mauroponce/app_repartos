require "test_helper"

class ContainerBalances::LedgerTest < ActiveSupport::TestCase
  setup do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Libro de envases")
    @company = Company.create!(name: "Libro de envases", province_name: "Buenos Aires",
      business_type: "water_delivery", water_price_20l: 1000, water_price_12l: 600)
    @admin = @company.users.create!(name: "Admin", email_address: "ledger-admin@test.com", password: "password123", role: "admin")
    @driver = @company.users.create!(name: "Chofer", email_address: "ledger-driver@test.com", password: "password123", role: "driver")
    @customer = @company.customers.create!(name: "Cliente", street: "Mitre", locality: locality, water_account_opening_known: true)
    @type = @company.returnable_container_types.find_by!(historical_key: "water_20l")
    @route = @company.delivery_routes.create!(scheduled_date: Date.current, driver: @driver, status: "published")
    @stop = @company.stops.create!(scheduled_date: Date.current, customer: @customer, delivery_route: @route,
      water_planned_20l: 2, water_unit_price_20l: 1000)
  end

  test "late offline delivery stays in ledger without changing the physical count and retry is idempotent" do
    count = ContainerBalances::SetBalance.call(customer: @customer, type: @type, quantity: 5,
      actor: @admin, reason: "Conteo físico de la tarde")
    operation_id = SecureRandom.uuid
    request = { operation_id: operation_id, action: "close_stop", payload: {
      stop_id: @stop.id, payload_version: 2, water_visit_version: @stop.water_visit_version,
      status: "delivered", water_delivered_20l: 2, payments: {} } }
    first = DriverSync::ProcessOperation.new(user: @driver, params: request).call
    assert_equal "applied", first.operation.status, first.operation.error_message
    assert_equal 5, count.reload.quantity
    assert count.needs_review?
    movement = @stop.water_container_movements.find_by!(returnable_container_type: @type)
    assert_equal [ 2, false, 5, 7 ], [ movement.delta, movement.applied_to_balance?, movement.balance_before, movement.balance_after ]
    assert_equal 2000, @stop.reload.water_delivered_value
    assert_equal 1, @stop.water_account_entries.where(kind: "sale").count
    assert DriverSync::ProcessOperation.new(user: @driver, params: request).call.idempotent_replay
    assert_equal 1, @stop.water_container_movements.count
    assert_equal 5, count.reload.quantity
    assert_includes ContainerBalances::Audit.new(company: @company).call.map(&:code), "pending_reconciliation"
    insights = ContainerBalances::Insights.new(company: @company, from: Date.current, to: Date.current)
    assert_equal 1, insights.call[:reconcile_customers]
    assert_equal [ @customer.id ], insights.scope_for("reconcile").pluck(:id)
  end

  test "correction of a visit before a count remains pending and the stale count is rejected" do
    count = ContainerBalances::SetBalance.call(customer: @customer, type: @type, quantity: 5,
      actor: @admin, reason: "Conteo físico confirmado")
    original_id = @customer.water_container_movements.maximum(:id)
    ContainerBalances::ApplyCorrection.call(stop: @stop, actor: @admin, deltas: { @type.id => -2 },
      reason: "Corrección de visita anterior")
    assert_equal 5, count.reload.quantity
    assert count.needs_review?
    assert_not @customer.water_container_movements.last.applied_to_balance?
    assert_raises(ContainerBalances::SetBalance::InvalidBalance) do
      ContainerBalances::SetBalance.call(customer: @customer, type: @type, quantity: 4,
        actor: @admin, reason: "Nuevo conteo físico confirmado", expected_movement_id: original_id)
    end
    assert_equal 2, @customer.water_container_movements.count
  end

  test "same day online visit after a physical count is conservatively pending" do
    count = ContainerBalances::SetBalance.call(customer: @customer, type: @type, quantity: 5,
      actor: @admin, reason: "Conteo físico al mediodía")
    result = DriverSync::ProcessOperation.new(user: @driver, params: { operation_id: SecureRandom.uuid,
      action: "close_stop", payload: { stop_id: @stop.id, payload_version: 2,
        water_visit_version: @stop.water_visit_version, status: "delivered",
        water_delivered_20l: 1, payments: {} } }).call

    assert_equal "applied", result.operation.status
    assert_equal [ 5, true ], [ count.reload.quantity, count.needs_review? ]
    assert_not @customer.water_container_movements.last.applied_to_balance?
  end

  test "new count includes previously pending movements through an auditable reference" do
    ContainerBalances::SetBalance.call(customer: @customer, type: @type, quantity: 5,
      actor: @admin, reason: "Primer conteo físico")
    ContainerBalances::ApplyCorrection.call(stop: @stop, actor: @admin, deltas: { @type.id => 2 },
      reason: "Entrega previa sin sincronizar")
    pending_id = @customer.water_container_movements.maximum(:id)
    count = ContainerBalances::SetBalance.call(customer: @customer, type: @type, quantity: 6,
      actor: @admin, reason: "Nuevo conteo físico completo")
    assert_equal [ 6, false ], [ count.quantity, count.needs_review? ]
    assert_equal pending_id, @customer.water_container_movements.last.physical_count_reference_id
    assert_equal @customer.water_container_movements.last.id, count.last_physical_count_movement_id
    assert_equal 0, ContainerBalances::Insights.new(company: @company).call[:reconcile_customers]
  end

  test "audit reports unbacked confirmed opening and isolates companies" do
    @customer.customer_container_balances.create!(company: @company, returnable_container_type: @type,
      quantity: 0, opening_known: true, ledger_write: true)
    assert_includes ContainerBalances::Audit.new(company: @company).call.map(&:code), "unbacked_opening"
    other = Company.create!(name: "Otra agua", province_name: "Buenos Aires", business_type: "water_delivery",
      water_price_20l: 1000, water_price_12l: 600)
    assert_empty ContainerBalances::Audit.new(company: other).call
  end

  test "audit identifies duplicate sources invalid references and differences without writing" do
    balance = ContainerBalances::SetBalance.call(customer: @customer, type: @type, quantity: 4,
      actor: @admin, reason: "Conteo físico inicial")
    first = @company.water_container_movements.create!(customer: @customer, stop: @stop,
      returnable_container_type: @type, size_liters: 20, kind: "closure", delta: 1,
      balance_before: 4, balance_after: 5)
    second = @company.water_container_movements.create!(customer: @customer, stop: @stop,
      returnable_container_type: @type, size_liters: 20, kind: "closure", delta: 1,
      balance_before: 5, balance_after: 6)
    balance.update_columns(quantity: 7, last_physical_count_movement_id: second.id)
    other = Company.create!(name: "Otra agua", province_name: "Buenos Aires", business_type: "water_delivery",
      water_price_20l: 1000, water_price_12l: 600)
    foreign = other.users.create!(name: "Otro", email_address: "audit-foreign@test.com", password: "password123", role: "admin")
    first.update_columns(actor_id: foreign.id)
    before = [ balance.reload.attributes, first.reload.attributes, second.reload.attributes ]

    codes = ContainerBalances::Audit.new(company: @company).call.map(&:code)

    assert_includes codes, "duplicate_movement"
    assert_includes codes, "invalid_count_reference"
    assert_includes codes, "balance_mismatch"
    assert_includes codes, "invalid_association"
    assert_equal before, [ balance.reload.attributes, first.reload.attributes, second.reload.attributes ]
    assert_empty ContainerBalances::Audit.new(company: other).call
  end
end
