require "test_helper"

class CustomerProductSettingsTest < ActionDispatch::IntegrationTest
  setup do
    @locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Preferencias")
    @company = Company.create!(name: "Agua", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 1000, water_price_12l: 800)
    admin = @company.users.create!(name: "Admin", email_address: "customer-products@test.com", password: "password123", role: "admin")
    post session_path, params: { email_address: admin.email_address, password: "password123" }
    @water = @company.products.find_by!(historical_key: "water_20l")
    @soda = @company.products.create!(name: "Soda", price: 500)
  end

  test "customer creation and edits persist consumption and special price without changing financial history" do
    post admin_customers_path, params: { customer: { name: "Ana", street: "Mitre", locality_id: @locality.id }, work_mode: "one_off",
      customer_products_present: "1", usual_products: [ { product_id: @water.id, quantity: "2" }, { product_id: @soda.id, quantity: "3" } ],
      special_prices: [ { product_id: @water.id, price: "0" } ] }
    assert_redirected_to admin_customers_path
    customer = @company.customers.find_by!(name: "Ana")
    assert_equal 2, customer.water_usual_20l
    assert_equal 3, customer.customer_products.find_by!(product: @soda).usual_quantity
    assert_equal 0, customer.customer_products.find_by!(product: @water).special_price
    assert_empty customer.water_container_movements
    assert_empty customer.water_account_entries
    patch admin_customer_path(customer), params: { customer: { name: "Ana", street: "Mitre", locality_id: @locality.id }, work_mode: "one_off",
      customer_products_present: "1", usual_products: [ { product_id: @water.id, quantity: "2" } ], special_prices: [ { product_id: @soda.id, price: "250" } ] }
    assert_redirected_to admin_customers_path
    assert_nil customer.customer_products.find_by!(product: @water).special_price
    assert_equal 2, customer.reload.water_usual_20l
    assert_equal 250, customer.customer_products.find_by!(product: @soda).special_price
    assert_nil customer.customer_products.find_by!(product: @soda).usual_quantity
  end

  test "planning and manual new stops use special prices while existing visit prices remain frozen" do
    customer = @company.customers.create!(name: "Ana", street: "Mitre", locality: @locality, water_usual_20l: 2)
    entry = customer.customer_products.find_by!(product: @water)
    entry.update!(special_price: 250)
    date = Date.current
    schedule = customer.customer_schedules.create!(weekday: date.cwday, starts_on: date, interval_weeks: 1, company: @company)
    Planning::MaterializeDayStops.new(company: @company, scheduled_date: date).call
    stop = @company.stops.find_by!(customer_schedule: schedule)
    assert_equal 250, stop.water_unit_price_20l
    assert_equal 500, stop.amount_to_collect
    entry.update!(special_price: 700)
    customer.update!(water_usual_20l: 3)
    Planning::SyncCustomerFutureStops.new(customer: customer, previous_usual_driver_id: nil).call
    assert_equal 250, stop.reload.water_unit_price_20l
    assert_equal 750, stop.amount_to_collect
    post admin_stops_path, params: { stop: { customer_id: customer.id, scheduled_date: date + 1.day, water_planned_20l: 2, water_planned_12l: 0 } }
    assert_response :redirect
    assert_equal 700, @company.stops.find_by!(customer: customer, scheduled_date: date + 1.day).water_unit_price_20l
  end

  test "general profile cannot use customer product settings" do
    general = Company.create!(name: "General", province_name: "Buenos Aires")
    admin = general.users.create!(name: "Admin general", email_address: "customer-general@test.com", password: "password123", role: "admin")
    post session_path, params: { email_address: admin.email_address, password: "password123" }
    post admin_customers_path, params: { customer: { name: "General", street: "Mitre", locality_id: @locality.id }, work_mode: "one_off",
      customer_products_present: "1", usual_products: [ { product_id: @soda.id, quantity: "2" } ] }
    assert_response :unprocessable_entity
    assert_empty general.customers
  end

  test "drivers cannot modify customer product settings" do
    customer = @company.customers.create!(name: "Ana", street: "Mitre", locality: @locality)
    driver = @company.users.create!(name: "Chofer", email_address: "customer-driver@test.com", password: "password123", role: "driver")
    post session_path, params: { email_address: driver.email_address, password: "password123" }
    patch admin_customer_path(customer), params: { customer: { name: "Ana" }, customer_products_present: "1",
      usual_products: [ { product_id: @water.id, quantity: "5" } ] }
    assert_response :redirect
    assert_equal 0, customer.reload.water_usual_20l
    assert_empty customer.customer_products
  end

  test "foreign products and invalid data roll back all customer changes" do
    customer = @company.customers.create!(name: "Ana", street: "Mitre", locality: @locality, water_usual_20l: 2)
    other = Company.create!(name: "Otra", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 100, water_price_12l: 80)
    [ { product_id: other.products.first.id, quantity: "1" }, { product_id: @water.id, quantity: "-1" } ].each do |row|
      patch admin_customer_path(customer), params: { customer: { name: "Cambió", street: "Mitre", locality_id: @locality.id }, work_mode: "one_off",
        customer_products_present: "1", usual_products: [ row ] }
      assert_response :unprocessable_entity
      assert_equal "Ana", customer.reload.name
      assert_equal 2, customer.water_usual_20l
    end
    foreign_customer = other.customers.create!(street: "Mitre", locality: @locality)
    patch admin_customer_path(foreign_customer), params: { customer: { name: "Ajeno" }, customer_products_present: "1" }
    assert_response :not_found
  end
end
