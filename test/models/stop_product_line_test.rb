require "test_helper"
require Rails.root.join("db/migrate/20261223040000_create_stop_product_lines")
require Rails.root.join("db/migrate/20261223050000_add_dynamic_returnable_containers")
require Rails.root.join("db/migrate/20261223050100_strengthen_returnable_constraints")
require Rails.root.join("db/migrate/20261230140000_remove_product_container_factor")

class StopProductLineTest < ActiveSupport::TestCase
  def after_teardown
    super
    ActiveRecord::Base.connection_pool.connections.each(&:clear_cache!)
  end

  setup do
    @locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Líneas")
    @company = Company.create!(name: "Agua", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 1000, water_price_12l: 800)
    @customer = @company.customers.create!(name: "Cliente", street: "Mitre", locality: @locality, water_usual_20l: 2)
    @water = @company.products.find_by!(historical_key: "water_20l")
    @soda = @company.products.create!(name: "Soda", price: 300, sale_unit: "pack")
  end

  test "materialization snapshots all products and excludes additional products from operational totals" do
    @customer.customer_products.create!(company: @company, product: @soda, usual_quantity: 3, special_price: 250)
    hidden = @company.products.create!(name: "Otro producto", price: 50)
    @customer.customer_products.create!(company: @company, product: hidden, usual_quantity: 1)
    @customer.customer_schedules.create!(company: @company, weekday: Date.current.cwday, interval_weeks: 1, starts_on: Date.current)
    Planning::MaterializeDayStops.new(company: @company, scheduled_date: Date.current).call
    stop = @company.stops.find_by!(customer: @customer)
    water = stop.stop_product_lines.find_by!(product: @water)
    soda = stop.stop_product_lines.find_by!(product: @soda)
    assert_equal [ 2, 1000, true ], [ water.planned_quantity, water.unit_price, water.operational ]
    assert_equal [ 3, 300, false ], [ soda.planned_quantity, soda.unit_price, soda.operational ]
    assert_equal 2000, stop.amount_to_collect
    assert stop.stop_product_lines.exists?(product: hidden)
    @soda.update!(name: "Soda nueva", sale_unit: "crate", price: 500)
    assert_equal [ "Soda", "pack", 300 ], [ soda.reload.product_name, soda.sale_unit, soda.unit_price ]
    assert_not soda.update(operational: true)
    assert_not soda.update(delivered_quantity: 1)
  end

  test "historical formats without price are omitted from new visits" do
    @company.update!(water_price_12l: nil)
    @customer.customer_schedules.create!(company: @company, weekday: Date.current.cwday, interval_weeks: 1, starts_on: Date.current)
    Planning::MaterializeDayStops.new(company: @company, scheduled_date: Date.current).call
    stop = @company.stops.find_by!(customer: @customer)
    assert_not stop.stop_product_lines.joins(:product).exists?(products: { historical_key: "water_12l" })
    assert_nil stop.water_unit_price_12l
    assert_empty StopProductLines::IntegrityAudit.call(company: @company)[:missing]
  end

  test "legacy updates synchronize and preserve frozen prices and snapshots" do
    stop = @company.stops.create!(customer: @customer, scheduled_date: Date.current, water_planned_20l: 2, water_unit_price_20l: 1000)
    line = stop.stop_product_lines.find_by!(product: @water)
    @company.update!(water_price_20l: 2000)
    @water.reload.update!(name: "Bidón renombrado")
    stop.update!(water_delivered_20l: 3, water_pending_20l_count: 1)
    assert_equal [ 2, 3, 1, 1000 ], [ line.reload.planned_quantity, line.delivered_quantity, line.pending_quantity, line.unit_price ]
    assert_equal "Bidón de agua de 20 L", line.product_name
    assert_equal 3000, line.subtotal
    assert_equal 3000, stop.water_delivered_value
    assert_not line.update(delivered_quantity: 9)
    assert_not line.destroy
    assert_not stop.update(water_unit_price_20l: 1)
  end

  test "closure calculator handles multiple products and validates quantities and prices" do
    item = StopProductLines::ClosureCalculation::Item
    water = item.new(label: "Agua", planned_quantity: 2, delivered_quantity: 2, pending_quantity: 0, unit_price: BigDecimal("5000"))
    soda = item.new(label: "Soda", planned_quantity: 3, delivered_quantity: 3, pending_quantity: 0, unit_price: BigDecimal("1800"))
    closure = StopProductLines::ClosureCalculation.new(status: "delivered", items: [ water, soda ])
    closure.validate!
    assert_equal 15400, closure.sale_value
    soda.delivered_quantity = -1
    assert_raises(StopProductLines::ClosureCalculation::InvalidClosure) { closure.validate! }
    soda.delivered_quantity = 1
    soda.unit_price = BigDecimal("-1")
    assert_raises(StopProductLines::ClosureCalculation::InvalidClosure) { closure.validate! }
  end

  test "migration preserves historical values and reports missing prices" do
    stop = @company.stops.create!(customer: @customer, scheduled_date: Date.current, status: "delivered",
      water_planned_20l: 4, water_delivered_20l: 3, water_pending_20l_count: 1, water_unit_price_20l: "123.45",
      water_delivered_12l: 1, water_unit_price_12l: nil)
    @company.water_account_entries.create!(customer: @customer, stop: stop, kind: "sale", amount: "370.35")
    original_value = stop.water_delivered_value
    migration = CreateStopProductLines.new
    migration.suppress_messages do
      constraints_migration = StrengthenReturnableConstraints.new
      dynamic_migration = AddDynamicReturnableContainers.new
      removed_factor_migration = RemoveProductContainerFactor.new
      removed_factor_migration.down
      constraints_migration.down
      dynamic_migration.down
      migration.down
      migration.up
      dynamic_migration.up
      constraints_migration.up
      removed_factor_migration.up
    end
    water = stop.stop_product_lines.find_by!(product: @water)
    assert_equal [ 4, 3, 1, BigDecimal("123.45") ], [ water.planned_quantity, water.delivered_quantity, water.pending_quantity, water.unit_price ]
    assert_equal original_value, stop.water_delivered_value
    assert_equal BigDecimal("370.35"), @customer.water_account_balance
    missing_price = stop.stop_product_lines.joins(:product).find_by!(products: { historical_key: "water_12l" })
    assert_nil missing_price.unit_price
    assert_nil missing_price.subtotal
    audit = StopProductLines::IntegrityAudit.call(company: @company)
    assert_empty audit[:missing]
    assert_empty audit[:mismatched]
    assert_includes audit[:delivered_without_price], [ stop.id, "water_12l" ]
    assert_equal 2, stop.stop_product_lines.count
  end

  test "legacy offline closure is idempotent and dynamic payload is rejected" do
    driver = @company.users.create!(name: "Chofer", email_address: "line-driver@test.com", password: "password123", role: "driver")
    route = @company.delivery_routes.create!(scheduled_date: Date.current, driver: driver, status: "published")
    stop = @company.stops.create!(customer: @customer, delivery_route: route, scheduled_date: Date.current,
      water_planned_20l: 2, water_unit_price_20l: 1000)
    payload = { stop_id: stop.id, payload_version: 2, water_visit_version: stop.water_visit_version,
      status: "delivered", water_delivered_20l: 2, payments: { cash: "500" } }
    rejected = DriverSync::ProcessOperation.new(user: driver, params: { operation_id: SecureRandom.uuid, action: "close_stop",
      payload: payload.merge(product_lines: [ { product_id: @soda.id, delivered_quantity: 1 } ]) }).call
    assert_equal "rejected", rejected.operation.status
    assert_equal 0, stop.water_account_entries.count
    operation_id = SecureRandom.uuid
    params = { operation_id: operation_id, action: "close_stop", payload: payload }
    first = DriverSync::ProcessOperation.new(user: driver, params: params).call
    replay = DriverSync::ProcessOperation.new(user: driver, params: params).call
    assert_equal "applied", first.operation.status, first.operation.error_message
    assert replay.idempotent_replay
    assert_equal 2, stop.stop_product_lines.find_by!(product: @water).delivered_quantity
    assert_equal 2000, stop.reload.water_delivered_value
    assert_equal 1, stop.water_account_entries.where(kind: "sale").count
    assert_equal 1, stop.water_payments.count
    assert_equal 1500, @customer.water_account_balance
    duplicate = DriverSync::ProcessOperation.new(user: driver, params: params.merge(operation_id: SecureRandom.uuid)).call
    assert_equal "conflict", duplicate.operation.status
    assert_equal 1, stop.water_account_entries.where(kind: "sale").count
  end

  test "inconsistent lines stop financial processing" do
    stop = @company.stops.create!(customer: @customer, scheduled_date: Date.current, water_planned_20l: 2, water_unit_price_20l: 1000)
    stop.stop_product_lines.find_by!(product: @water).update_columns(planned_quantity: 3)
    audit = StopProductLines::IntegrityAudit.call(company: @company)
    assert_includes audit[:mismatched], [ stop.id, "water_20l" ]
    assert_raises(StopProductLines::SaleTotal::InconsistentLines) { stop.water_delivered_value }
  end

  test "company isolation and invalid fields are checked by model and database" do
    stop = @company.stops.create!(customer: @customer, scheduled_date: Date.current)
    other = Company.create!(name: "Otra", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 1, water_price_12l: 1)
    line = stop.stop_product_lines.new(company: @company, product: other.products.first, product_name: "Ajeno", sale_unit: "unit", planned_quantity: -1)
    assert_not line.valid?
    line.planned_quantity = 1
    assert_raises(ActiveRecord::InvalidForeignKey) { StopProductLine.transaction(requires_new: true) { line.save!(validate: false) } }
    line = stop.stop_product_lines.new(company: @company, product: @soda, product_name: "Soda", sale_unit: "unit", planned_quantity: -1)
    assert_raises(ActiveRecord::StatementInvalid) { StopProductLine.transaction(requires_new: true) { line.save!(validate: false) } }
    general = Company.create!(name: "General", province_name: "Buenos Aires")
    customer = general.customers.create!(name: "General", street: "Mitre", locality: @locality)
    visit = general.stops.create!(customer: customer, scheduled_date: Date.current)
    assert_empty visit.stop_product_lines
  end
end
