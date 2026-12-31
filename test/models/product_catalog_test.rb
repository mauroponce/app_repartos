require "test_helper"
require Rails.root.join("db/migrate/20261223140000_create_water_workbook_v2_audits")
require Rails.root.join("db/migrate/20261223160000_create_water_workbook_v2_drafts")
require Rails.root.join("db/migrate/20261223170000_create_water_import_locations")
require Rails.root.join("db/migrate/20261223020000_create_product_catalog")
require Rails.root.join("db/migrate/20261223030000_create_customer_products")
require Rails.root.join("db/migrate/20261223040000_create_stop_product_lines")
require Rails.root.join("db/migrate/20261223050000_add_dynamic_returnable_containers")
require Rails.root.join("db/migrate/20261223050100_strengthen_returnable_constraints")
require Rails.root.join("db/migrate/20261230140000_remove_product_container_factor")

class ProductCatalogTest < ActiveSupport::TestCase
  def after_teardown
    super
    ActiveRecord::Base.connection_pool.connections.each(&:clear_cache!)
  end

  setup do
    Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Banfield")
    @company = Company.create!(name: "Agua", province_name: "Buenos Aires", business_type: "water_delivery",
      water_price_20l: "1234.56", water_price_12l: nil, water_12l_enabled: false)
    @other = Company.create!(name: "Otra agua", province_name: "Buenos Aires", business_type: "water_delivery",
      water_price_20l: 500, water_price_12l: 300)
  end

  test "initial catalog preserves exact prices and seeding is idempotent" do
    Products::HistoricalCatalog.seed!(@company)
    assert_equal 2, @company.products.count
    assert_equal 2, @company.returnable_container_types.count
    assert_equal BigDecimal("1234.56"), @company.products.find_by!(historical_key: "water_20l").price
    product = @company.products.find_by!(historical_key: "water_12l")
    assert_nil product.price
    assert_equal "water_12l", product.returnable_container_type.historical_key
  end

  test "legacy prices synchronize atomically" do
    @company.update!(water_price_20l: "987.65", water_12l_enabled: true, water_price_12l: 700)
    assert_equal BigDecimal("987.65"), @company.products.find_by!(historical_key: "water_20l").price
    assert_equal 700, @company.products.find_by!(historical_key: "water_12l").price
    Company.transaction do
      @company.update!(water_price_20l: 10)
      raise ActiveRecord::Rollback
    end
    assert_equal BigDecimal("987.65"), @company.reload.water_price_20l
    assert_equal BigDecimal("987.65"), @company.products.find_by!(historical_key: "water_20l").price
  end

  test "additional products validate and share a container within their company" do
    container = @company.returnable_container_types.first
    product = @company.products.create!(name: "Soda", price: 100, sale_unit: "pack", returnable_container_type: container)
    assert @company.products.create!(name: "Otra soda", price: 0, returnable_container_type: container).persisted?
    product.assign_attributes(name: " ", price: -1, sale_unit: "other", position: -1)
    assert_not product.valid?
    assert_equal %i[name position price sale_unit], product.errors.attribute_names.sort
    product.assign_attributes(name: "Soda", price: 100, sale_unit: "unit", position: 0,
      returnable_container_type: @other.returnable_container_types.first)
    assert_not product.valid?
    assert_includes product.errors.attribute_names, :returnable_container_type
    assert_raises(ActiveRecord::InvalidForeignKey) do
      Product.transaction(requires_new: true) { product.save!(validate: false) }
    end
  end

  test "database rejects negative prices and duplicate historical keys" do
    product = @company.products.find_by!(historical_key: "water_20l")
    assert_raises(ActiveRecord::StatementInvalid) do
      Product.transaction(requires_new: true) { product.update_columns(price: -1) }
    end
    product.reload
    assert_raises(ActiveRecord::RecordNotUnique) do
      Product.transaction(requires_new: true) do
        duplicate = product.dup
        duplicate.save!(validate: false)
      end
    end
  end

  test "historical products cannot be changed incompatibly or destroyed" do
    product = @company.products.find_by!(historical_key: "water_20l")
    assert_not product.update(price: 1)
    product.reload
    assert_not product.update(historical_key: nil)
    assert_not product.destroy
    assert Product.exists?(product.id)
  end

  test "general companies do not receive products" do
    company = Company.create!(name: "General", province_name: "Buenos Aires")
    assert_empty company.products
    assert_empty company.returnable_container_types
    company.update!(water_price_20l: 500)
    assert_empty company.products
  end

  test "migration backfills existing companies without changing other records" do
    general = Company.create!(name: "General", province_name: "Buenos Aires")
    migration = CreateProductCatalog.new
    migration.suppress_messages do
      audit_migration = CreateWaterWorkbookV2Audits.new
      draft_migration = CreateWaterWorkbookV2Drafts.new
      locations_migration = CreateWaterImportLocations.new
      locations_migration.migrate(:down)
      draft_migration.migrate(:down)
      audit_migration.migrate(:down)
      customer_products_migration = CreateCustomerProducts.new
      dynamic_migration = AddDynamicReturnableContainers.new
      removed_factor_migration = RemoveProductContainerFactor.new
      constraints_migration = StrengthenReturnableConstraints.new
      removed_factor_migration.down
      constraints_migration.down
      dynamic_migration.down
      stop_lines_migration = CreateStopProductLines.new
      stop_lines_migration.down
      customer_products_migration.down
      connection = ActiveRecord::Base.connection
      connection.remove_foreign_key :route_load_movements, :products
      connection.remove_foreign_key :route_load_movements, :returnable_container_types
      connection.remove_foreign_key :commercial_opportunities, :products
      migration.down
      migration.up
      connection.add_foreign_key :route_load_movements, :products
      connection.add_foreign_key :route_load_movements, :returnable_container_types
      connection.add_foreign_key :commercial_opportunities, :products
      customer_products_migration.up
      stop_lines_migration.up
      dynamic_migration.up
      constraints_migration.up
      removed_factor_migration.up
      audit_migration.migrate(:up)
      draft_migration.migrate(:up)
      locations_migration.migrate(:up)
    end
    assert_equal 2, @company.products.count
    assert_equal BigDecimal("1234.56"), @company.products.find_by!(historical_key: "water_20l").price
    assert_nil @company.products.find_by!(historical_key: "water_12l").price
    assert_equal 2, @other.products.count
    assert_empty general.products
    assert_equal 2, @company.returnable_container_types.count
  end
end
