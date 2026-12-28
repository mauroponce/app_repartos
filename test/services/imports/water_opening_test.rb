require "test_helper"

class Imports::WaterOpeningTest < ActiveSupport::TestCase
  setup do
    @locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Apertura Test")
    @company = Company.create!(name: "Apertura Test", province_name: "Buenos Aires",
      business_type: "water_delivery", water_price_20l: 5000, water_price_12l: 3000)
    @admin = @company.users.create!(name: "Admin", email_address: "opening-admin@test.com",
      password: "Password123!", role: "admin")
  end

  test "deterministic money parser distinguishes blank zero and ambiguous thousands" do
    values, error = Imports::WaterOpeningAmounts.parse({ water_opening_debt: "1.234,50" }, enabled: true)
    assert_nil error
    assert_equal BigDecimal("1234.50"), values[:water_opening_debt]
    assert_nil values[:water_opening_credit]
    assert_equal 0, Imports::WaterOpeningAmounts.parse({ water_opening_debt: "0" }, enabled: true).first[:water_opening_debt]
    assert_nil Imports::WaterOpeningAmounts.parse({}, enabled: true).first[:water_opening_debt]
    assert_not_nil Imports::WaterOpeningAmounts.parse({ water_opening_debt: "1.234" }, enabled: true).last
    assert_not_nil Imports::WaterOpeningAmounts.parse({ water_opening_debt: "10", water_opening_credit: "5" }, enabled: true).last
  end

  test "opening imports once and reimport preserves the original opening" do
    first = make_import(debt: 6000)
    Imports::CommitImport.new(first).call
    customer = @company.customers.find_by!(external_code: "0007")
    assert_equal 6000, customer.water_account_balance
    assert customer.water_account_opening_known?
    assert_equal 2, customer.water_usual_20l
    assert_nil customer.container_note

    second = make_import(debt: 6000)
    Imports::CommitImport.new(second).call
    assert_equal 1, customer.water_account_entries.where(kind: "opening").count
    assert_equal 6000, customer.water_account_balance
  end


  test "reimportación distinta rechaza reemplazar la apertura de envases" do
    first = make_import(debt: 6000)
    first.rows.sole.update!(water_initial_20l: 3, water_initial_12l: 0)
    Imports::CommitImport.new(first).call
    customer = @company.customers.find_by!(external_code: "0007")
    second = make_import(debt: 6000)
    second.rows.sole.update!(water_initial_20l: 8, water_initial_12l: 4)
    assert_raises(ArgumentError) { Imports::CommitImport.new(second).call }
    assert_equal "3 bidones de 20 L, 0 bidones de 12 L", customer.reload.container_note
    assert_equal [ 3, 0 ], [ 20, 12 ].map { |size| customer.customer_container_balances.find_by!(returnable_container_type: @company.returnable_container_types.find_by!(historical_key: "water_#{size}l")).quantity }
    assert_equal 2, customer.water_container_movements.count
    assert_equal 1, customer.water_account_entries.where(kind: "opening").count
  end

  test "envases omitidos conservan la nota existente" do
    first = make_import(debt: 6000)
    first.rows.sole.update!(water_initial_20l: 3)
    Imports::CommitImport.new(first).call
    second = make_import(debt: 6000)
    Imports::CommitImport.new(second).call
    assert_equal "3 bidones de 20 L", @company.customers.find_by!(external_code: "0007").container_note
  end

  test "changed opening cannot overwrite customer history" do
    Imports::CommitImport.new(make_import(debt: 6000)).call
    changed = make_import(debt: 5000)
    assert_raises(ArgumentError) { Imports::CommitImport.new(changed).call }
    assert_equal "ready_for_review", changed.reload.status
    assert_equal 6000, @company.customers.find_by!(external_code: "0007").water_account_balance
  end

  test "imported zero containers are a known structured opening" do
    batch = make_import(debt: nil)
    batch.rows.sole.update!(water_initial_20l: 0)
    Imports::CommitImport.new(batch).call
    customer = @company.customers.find_by!(external_code: "0007")
    assert_equal "0 bidones de 20 L", customer.container_note
    assert_equal [ 0, true ], customer.customer_container_balances.first.attributes.values_at("quantity", "opening_known")
    assert_equal 1, customer.water_container_movements.count
    assert_not customer.water_account_opening_known?
  end

  test "incomplete included row rolls back the whole water import" do
    batch = make_import(debt: 6000)
    batch.rows.create!(company: @company, row_number: 3,
      normalized_name: "Sin localidad", normalized_street: "Mitre", location_status: "unlocated")
    assert_raises(ArgumentError) { Imports::CommitImport.new(batch).call }
    assert_equal "ready_for_review", batch.reload.status
    assert_equal 0, @company.customers.count
    batch.rows.find_by!(row_number: 3).update!(excluded: true)
    Imports::CommitImport.new(batch).call
    assert_equal "completed", batch.reload.status
    assert_equal 1, @company.customers.count
  end

  private

  def make_import(debt:)
    batch = @company.customer_imports.create!(uploaded_by: @admin, status: "ready_for_review", total_rows: 1)
    batch.rows.create!(company: @company, row_number: 2,
      normalized_external_code: "0007", normalized_name: "Casa Pérez", normalized_street: "Mitre",
      normalized_street_number: "123", locality: @locality, location_status: "unlocated",
      water_usual_20l: 2, water_opening_debt: debt)
    batch
  end
end
