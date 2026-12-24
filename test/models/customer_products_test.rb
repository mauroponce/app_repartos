require "test_helper"
require Rails.root.join("db/migrate/20261223140000_create_water_workbook_v2_audits")
require Rails.root.join("db/migrate/20261223160000_create_water_workbook_v2_drafts")
require Rails.root.join("db/migrate/20261223170000_create_water_import_locations")
require Rails.root.join("db/migrate/20261223030000_create_customer_products")
require Rails.root.join("db/migrate/20261223040000_create_stop_product_lines")
require Rails.root.join("db/migrate/20261223050000_add_dynamic_returnable_containers")
require Rails.root.join("db/migrate/20261223050100_strengthen_returnable_constraints")

class CustomerProductsTest < ActiveSupport::TestCase
  def after_teardown
    super
    ActiveRecord::Base.connection_pool.connections.each(&:clear_cache!)
  end

  setup do
    @locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Productos cliente")
    @company = Company.create!(name: "Agua", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 1000, water_price_12l: 800)
    @customer = @company.customers.create!(name: "Cliente", street: "Mitre", locality: @locality)
    @water = @company.products.find_by!(historical_key: "water_20l")
    @soda = @company.products.create!(name: "Soda", price: 500)
  end

  test "configurations resolve special zero and general prices independently" do
    assert_empty @customer.customer_products
    configure([ row(@water, 2), row(@soda, 3) ], [ price(@soda, "0") ])
    assert_equal 2, @customer.reload.water_usual_20l
    assert_equal 3, @customer.customer_products.find_by!(product: @soda).usual_quantity
    assert_equal 0, CustomerProducts::PriceResolver.call(customer: @customer, product: @soda)
    assert_equal 1000, CustomerProducts::PriceResolver.call(customer: @customer, product: @water)
    configure([ row(@water, 2) ], [ price(@soda, "250.50") ])
    assert_nil @customer.customer_products.find_by!(product: @soda).usual_quantity
    assert_equal BigDecimal("250.50"), CustomerProducts::PriceResolver.call(customer: @customer, product: @soda)
    configure([ row(@water, 2) ], [])
    assert_equal 500, CustomerProducts::PriceResolver.call(customer: @customer, product: @soda)
    @soda.update!(price: 650)
    assert_equal 650, CustomerProducts::PriceResolver.call(customer: @customer, product: @soda)
    assert_equal 2, @customer.customer_products.find_by!(product: @water).usual_quantity
    configure([], [ price(@water, "0") ])
    assert_equal 0, @customer.reload.water_usual_20l
    assert_nil @customer.customer_products.find_by!(product: @water).usual_quantity
    assert_equal 0, CustomerProducts::PriceResolver.call(customer: @customer, product: @water)
  end

  test "rejects invalid duplicate foreign and inactive configurations atomically" do
    configure([ row(@water, 2), row(@soda, 1) ], [])
    [ [ row(@water, -1) ], [ row(@water, 1), row(@water, 2) ], [ row(@water, "1.5") ] ].each do |rows|
      assert_raises(CustomerProducts::UpdateConfiguration::InvalidInput) { configure(rows, []) }
      assert_equal 2, @customer.reload.water_usual_20l
    end
    assert_raises(CustomerProducts::UpdateConfiguration::InvalidInput) { configure([], [ price(@water, "-1") ]) }
    other = Company.create!(name: "Otra", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 1, water_price_12l: 1)
    assert_raises(CustomerProducts::UpdateConfiguration::InvalidInput) { configure([ row(other.products.first, 1) ], []) }
    @soda.update!(active: false)
    assert_raises(CustomerProducts::UpdateConfiguration::InvalidInput) { configure([ row(@soda, 2) ], []) }
    configure([ row(@soda, 1) ], [])
    assert_equal 1, @customer.customer_products.find_by!(product: @soda).usual_quantity
    configure([], [])
    assert_empty @customer.customer_products
    assert_equal 0, @customer.reload.water_usual_20l
    assert_raises(CustomerProducts::UpdateConfiguration::InvalidInput) { configure([ row(@soda, 1) ], []) }
  end

  test "legacy writes and database constraints protect tenant and quantities" do
    @customer.update!(water_usual_20l: 4)
    entry = @customer.customer_products.find_by!(product: @water)
    assert_equal 4, entry.usual_quantity
    assert_not entry.update(usual_quantity: 2)
    assert_not entry.destroy
    @customer.update!(water_usual_20l: 0)
    assert_not CustomerProduct.exists?(entry.id)
    other = Company.create!(name: "Otra", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 1, water_price_12l: 1)
    foreign = CustomerProduct.new(company: @company, customer: @customer, product: other.products.first, usual_quantity: 1)
    assert_not foreign.valid?
    assert_raises(ActiveRecord::InvalidForeignKey) { CustomerProduct.transaction(requires_new: true) { foreign.save!(validate: false) } }
    configure([ row(@soda, 2) ], [])
    duplicate = @customer.customer_products.find_by!(product: @soda).dup
    assert_not duplicate.valid?
    assert_raises(ActiveRecord::RecordNotUnique) { CustomerProduct.transaction(requires_new: true) { duplicate.save!(validate: false) } }
  end

  test "migration preserves quantities and existing balances" do
    @customer.update!(water_usual_20l: 4, water_usual_12l: 2)
    Water::AdjustBalance.new(customer: @customer, size_liters: 20, new_balance: 3, actor: nil, reason: "Inicial", kind: "initial").call
    @company.water_account_entries.create!(customer: @customer, kind: "opening", amount: 300)
    stop = @company.stops.create!(customer: @customer, scheduled_date: Date.current, water_unit_price_20l: 777)
    migration = CreateCustomerProducts.new
    migration.suppress_messages do
      audit_migration = CreateWaterWorkbookV2Audits.new
      draft_migration = CreateWaterWorkbookV2Drafts.new
      locations_migration = CreateWaterImportLocations.new
      locations_migration.migrate(:down)
      draft_migration.migrate(:down)
      audit_migration.migrate(:down)
      dynamic_migration = AddDynamicReturnableContainers.new
      constraints_migration = StrengthenReturnableConstraints.new
      constraints_migration.down
      dynamic_migration.down
      stop_lines_migration = CreateStopProductLines.new
      stop_lines_migration.down
      migration.down
      migration.up
      stop_lines_migration.up
      dynamic_migration.up
      constraints_migration.up
      audit_migration.migrate(:up)
      draft_migration.migrate(:up)
      locations_migration.migrate(:up)
    end
    assert_equal [ 4, 2 ], %w[water_20l water_12l].map { |key| @customer.customer_products.joins(:product).find_by!(products: { historical_key: key }).usual_quantity }
    assert_equal 3, @customer.reload.water_balance_20l
    assert_equal 2, @customer.customer_products.count
    assert_equal 1, @customer.water_container_movements.count
    assert_equal 1, @customer.water_account_entries.count
    assert_equal 300, @customer.water_account_balance
    assert_equal 777, stop.reload.water_unit_price_20l
  end

  private

  def row(product, quantity) = { product_id: product.id.to_s, quantity: quantity.to_s }
  def price(product, value) = { product_id: product.id.to_s, price: value }

  def configure(usual, prices)
    CustomerProducts::UpdateConfiguration.call(customer: @customer, usual_rows: usual, price_rows: prices)
  end
end
