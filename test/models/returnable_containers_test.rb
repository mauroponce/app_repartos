require "test_helper"
require Rails.root.join("db/migrate/20261223050000_add_dynamic_returnable_containers")
require Rails.root.join("db/migrate/20261223050100_strengthen_returnable_constraints")

class ReturnableContainersTest < ActiveSupport::TestCase
  def after_teardown
    super
    ActiveRecord::Base.connection_pool.connections.each(&:clear_cache!)
  end

  setup do
    @locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Envases dinámicos")
    @company = Company.create!(name: "Agua", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 1000, water_price_12l: 800)
    @admin = @company.users.create!(name: "Admin", email_address: "dynamic-containers@test.com", password: "password123", role: "admin")
    @customer = @company.customers.create!(name: "Cliente", street: "Mitre", locality: @locality)
    @type = @company.returnable_container_types.create!(name: "Sifón")
  end

  test "known zero differs from unknown and adjustments produce immutable movements" do
    assert_nil @customer.customer_container_balances.find_by(returnable_container_type: @type)
    adjust(0, kind: "initial")
    balance = @customer.customer_container_balances.find_by!(returnable_container_type: @type)
    assert balance.opening_known?
    assert_equal 0, balance.quantity
    assert_equal 1, @customer.water_container_movements.count
    assert_equal 0, @customer.water_container_movements.sole.delta
    adjust(0, kind: "initial")
    adjust(5)
    assert_equal 5, balance.reload.quantity
    movement = @customer.water_container_movements.order(:id).last
    assert_equal [ nil, @type.id, 5, 0, 5 ], [ movement.size_liters, movement.returnable_container_type_id, movement.delta, movement.balance_before, movement.balance_after ]
    assert_not movement.update(reason: "Modificado")
    assert_not movement.destroy
    assert_not balance.update(quantity: 10)
    assert_equal 0, @customer.water_account_balance
    assert_raises(Water::AdjustBalance::InvalidAdjustment) { adjust(2, kind: "initial") }
    assert_equal 2, @customer.water_container_movements.count
  end

  test "legacy balances preserve known and unknown states and movement linkage" do
    @customer.update!(water_balance_20l_known: false, water_balance_12l_known: true)
    type20 = @company.returnable_container_types.find_by!(historical_key: "water_20l")
    type12 = @company.returnable_container_types.find_by!(historical_key: "water_12l")
    assert_not @customer.customer_container_balances.find_by!(returnable_container_type: type20).opening_known?
    assert @customer.customer_container_balances.find_by!(returnable_container_type: type12).opening_known?
    Water::AdjustBalance.new(customer: @customer, container_type: type20, new_balance: 3, actor: @admin, reason: "Ajuste confirmado").call
    assert_equal 3, @customer.reload.water_balance_20l
    balance = @customer.customer_container_balances.find_by!(returnable_container_type: type20)
    assert_equal [ 3, true ], [ balance.quantity, balance.opening_known ]
    assert_equal type20.id, @customer.water_container_movements.sole.returnable_container_type_id
    assert_not balance.update(quantity: 9)
  end

  test "shared returnables, packs and disposable products calculate without assuming returns" do
    product = @company.products.create!(name: "Soda", price: 100, returnable_container_type: @type)
    pack = @company.products.create!(name: "Pack", price: 500, returnable_container_type: @type, containers_per_unit: 6)
    disposable = @company.products.create!(name: "Botellas", price: 200)
    stop = @company.stops.create!(customer: @customer, scheduled_date: Date.current)
    items = [ [ product, 2 ], [ pack, 1 ], [ disposable, 5 ] ].map do |entry, delivered|
      StopProductLine.new(company: @company, stop: stop, product: entry, product_name: entry.name, sale_unit: entry.sale_unit,
        container_snapshot_known: true, returnable_container_type: entry.returnable_container_type,
        containers_per_unit: entry.returnable_container_type_id ? entry.containers_per_unit : nil, delivered_quantity: delivered)
    end
    totals = ContainerBalances::VisitQuantities.call(company: @company, lines: items, returns: { @type.id => 1 })
    assert_equal({ delivered: 8, returned: 1 }, totals.fetch(@type.id))
    assert_equal 1, totals.size
    totals = ContainerBalances::VisitQuantities.call(company: @company, lines: [], returns: { @type.id => 2 })
    assert_equal({ delivered: 0, returned: 2 }, totals.fetch(@type.id))
  end

  test "new visit freezes type and conversion factor" do
    product = @company.products.create!(name: "Pack", price: 500, returnable_container_type: @type, containers_per_unit: 6)
    @customer.customer_products.create!(company: @company, product: product, usual_quantity: 2)
    @customer.customer_schedules.create!(company: @company, weekday: Date.current.cwday, interval_weeks: 1, starts_on: Date.current)
    Planning::MaterializeDayStops.new(company: @company, scheduled_date: Date.current).call
    line = @company.stops.find_by!(customer: @customer).stop_product_lines.find_by!(product: product)
    another = @company.returnable_container_types.create!(name: "Otro")
    product.update!(returnable_container_type: another, containers_per_unit: 4)
    assert_equal [ @type.id, 6, true ], [ line.reload.returnable_container_type_id, line.containers_per_unit, line.container_snapshot_known? ]
    assert_not line.update(containers_per_unit: 4)
  end

  test "tenant isolation, factor validation and driver authorization" do
    other = Company.create!(name: "Otra", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 1, water_price_12l: 1)
    foreign = other.returnable_container_types.first
    assert_raises(Water::AdjustBalance::InvalidAdjustment) { Water::AdjustBalance.new(customer: @customer, container_type: foreign, new_balance: 1, actor: @admin, reason: "Ajuste confirmado").call }
    driver = @company.users.create!(name: "Chofer", email_address: "dynamic-driver@test.com", password: "password123", role: "driver")
    assert_raises(Water::AdjustBalance::InvalidAdjustment) { Water::AdjustBalance.new(customer: @customer, container_type: @type, new_balance: 1, actor: driver, reason: "Ajuste confirmado").call }
    product = @company.products.new(name: "Pack", price: 50, returnable_container_type: @type, containers_per_unit: 0)
    assert_not product.valid?
    entry = @customer.customer_container_balances.new(company: @company, returnable_container_type: foreign, quantity: 1, opening_known: true)
    assert_not entry.valid?
    assert_raises(ActiveRecord::InvalidForeignKey) { CustomerContainerBalance.transaction(requires_new: true) { entry.save!(validate: false) } }
  end

  test "a conflicting balance rolls back the visit, sale and payments" do
    driver = @company.users.create!(name: "Chofer", email_address: "dynamic-close-driver@test.com", password: "password123", role: "driver")
    route = @company.delivery_routes.create!(scheduled_date: Date.current, driver: driver, status: "published")
    stop = @company.stops.create!(customer: @customer, delivery_route: route, scheduled_date: Date.current, water_planned_20l: 1, water_unit_price_20l: 1000)
    type = @company.returnable_container_types.find_by!(historical_key: "water_20l")
    @customer.customer_container_balances.find_by!(returnable_container_type: type).update_columns(quantity: 9)
    result = DriverSync::ProcessOperation.new(user: driver, params: { operation_id: SecureRandom.uuid, action: "close_stop", payload: {
      stop_id: stop.id, payload_version: 2, water_visit_version: stop.water_visit_version, status: "delivered", water_delivered_20l: 1, payments: { cash: "500" }
    } }).call
    assert_equal "rejected", result.operation.status
    assert_equal "pending", stop.reload.status
    assert_equal 0, stop.water_delivered_20l
    assert_equal 0, stop.stop_product_lines.joins(:product).find_by!(products: { historical_key: "water_20l" }).delivered_quantity
    assert_empty stop.water_account_entries
    assert_empty stop.water_payments
    assert_empty stop.water_container_movements
  end

  test "legacy writes do not hide a divergent projection" do
    type = @company.returnable_container_types.find_by!(historical_key: "water_20l")
    balance = @customer.customer_container_balances.find_by!(returnable_container_type: type)
    balance.update_columns(quantity: 9)
    assert_raises(ActiveRecord::RecordInvalid) { @customer.update!(water_balance_20l: 1) }
    assert_equal 0, @customer.reload.water_balance_20l
    assert_equal 9, balance.reload.quantity
  end

  test "migration keeps historic balances, known state and movement identity" do
    Water::AdjustBalance.new(customer: @customer, size_liters: 20, new_balance: 3, actor: @admin, reason: "Apertura", kind: "initial").call
    @customer.update!(water_balance_12l_known: false)
    movement = @customer.water_container_movements.sole
    product = @company.products.create!(name: "Soda", price: 100, returnable_container_type: @type, containers_per_unit: 6)
    @customer.customer_products.create!(company: @company, product: product, usual_quantity: 1)
    @customer.customer_schedules.create!(company: @company, weekday: Date.current.cwday, interval_weeks: 1, starts_on: Date.current)
    Planning::MaterializeDayStops.new(company: @company, scheduled_date: Date.current).call
    stop = @company.stops.find_by!(customer: @customer)
    assert stop.stop_product_lines.find_by!(product: product).container_snapshot_known?
    before = movement.attributes.slice("id", "customer_id", "size_liters", "delta", "balance_before", "balance_after", "created_at", "actor_id")
    constraints = StrengthenReturnableConstraints.new
    migration = AddDynamicReturnableContainers.new
    migration.suppress_messages { constraints.down; migration.down; migration.up; constraints.up }
    assert_equal before, movement.reload.attributes.slice(*before.keys)
    assert_not stop.stop_product_lines.find_by!(product: product).container_snapshot_known?
    assert_equal "water_20l", movement.returnable_container_type.historical_key
    type20 = @company.returnable_container_types.find_by!(historical_key: "water_20l")
    type12 = @company.returnable_container_types.find_by!(historical_key: "water_12l")
    assert_equal 3, @customer.customer_container_balances.find_by!(returnable_container_type: type20).quantity
    assert_not @customer.customer_container_balances.find_by!(returnable_container_type: type12).opening_known?
    report = ContainerBalances::IntegrityAudit.call(company: @company)
    assert_empty report[:missing_balances]
    assert_empty report[:balance_mismatches]
    assert_empty report[:movement_type_mismatches]
    assert_empty report[:last_balance_mismatches]
    assert_equal 1, @customer.water_container_movements.count
  end

  private

  def adjust(value, kind: "balance_correction")
    Water::AdjustBalance.new(customer: @customer, container_type: @type, new_balance: value,
      actor: @admin, reason: "Ajuste confirmado", kind: kind).call
  end
end
