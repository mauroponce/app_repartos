require "test_helper"

class ProductCatalogManagementTest < ActionDispatch::IntegrationTest
  setup do
    @locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Catálogo")
    @company = Company.create!(name: "Agua", province_name: "Buenos Aires", business_type: "water_delivery",
      water_price_20l: "1000.50", water_price_12l: "800.00")
    @other = Company.create!(name: "Otra", province_name: "Buenos Aires", business_type: "water_delivery",
      water_price_20l: 100, water_price_12l: 80)
    @admin = @company.users.create!(name: "Admin", email_address: "catalog-admin@test.com", password: "password123", role: "admin")
    sign_in(@admin)
  end

  test "create edit and reuse an existing container" do
    container = @company.returnable_container_types.first
    post admin_products_path, params: { product: { name: "Soda", price: "150.50", sale_unit: "pack", position: 3, active: true, returnable_container_type_id: container.id } }
    assert_redirected_to admin_products_path
    product = @company.products.find_by!(name: "Soda")
    assert_equal container.id, product.returnable_container_type_id
    assert_equal BigDecimal("150.50"), product.price
    patch admin_product_path(product), params: { product: { name: "Soda grande", price: "175.25", sale_unit: "crate", position: 1, active: true, returnable_container_type_id: product.returnable_container_type_id } }
    assert_redirected_to admin_products_path
    assert_equal BigDecimal("175.25"), product.reload.price
    assert product.reload.active?
    post admin_products_path, params: { product: { name: "Soda chica", price: "100", sale_unit: "unit", position: 0, active: true, returnable_container_type_id: product.returnable_container_type_id } }
    assert_equal 2, product.returnable_container_type.products.where(name: [ "Soda grande", "Soda chica" ]).count
  end

  test "retirar producto lo oculta para nuevas ventas y conserva la visita planificada" do
    product = @company.products.create!(name: "Soda", price: 150)
    customer = @company.customers.create!(name: "Cliente", street: "Mitre", locality: @locality)
    driver = @company.users.create!(name: "Repartidor", email_address: "retired-driver@test.com", password: "password123", role: "driver")
    route = @company.delivery_routes.create!(scheduled_date: Date.current, driver: driver, status: "published")
    stop = @company.stops.create!(customer: customer, scheduled_date: Date.current, delivery_route: route)
    stop.stop_product_lines.create!(company: @company, product: product, product_name: product.name,
      sale_unit: product.sale_unit, planned_quantity: 2, unit_price: 150, operational: false)

    patch toggle_active_admin_product_path(product)
    assert_redirected_to admin_products_path(filter: "retired")
    assert_not product.reload.active?
    assert product.retired_at.present?
    get admin_products_path
    assert_select "td", text: /Soda/, count: 0
    get admin_products_path(filter: "retired")
    assert_select "td", text: /Soda/
    assert_equal 150, stop.stop_product_lines.first.unit_price
    snapshot = DriverSync::CatalogSnapshot.new(company: @company, stops: [ stop ], actor: driver).for_stop(stop)
    planned = snapshot.fetch(:products).find { |item| item[:id] == product.id }
    assert_equal false, planned[:active]
    assert_equal true, planned[:available_for_delivery]
    assert_raises(CustomerProducts::UpdateConfiguration::InvalidInput) do
      CustomerProducts::UpdateConfiguration.call(customer: customer,
        usual_rows: [ { product_id: product.id, quantity: 1 } ], price_rows: [])
    end
    patch toggle_active_admin_product_path(product)
    assert product.reload.active?
    assert_nil product.retired_at
    assert_not product.destroy
  end

  test "historical prices update company and preserve existing visits while new planning uses price" do
    customer = @company.customers.create!(name: "Cliente", street: "Mitre", locality: @locality, water_usual_20l: 1)
    old_stop = @company.stops.create!(customer: customer, scheduled_date: Date.current, water_unit_price_20l: 1000.50)
    date = Date.current + 1.day
    @company.customer_schedules.create!(customer: customer, weekday: date.cwday, interval_weeks: 1, starts_on: date)
    product = @company.products.find_by!(historical_key: "water_20l")
    patch admin_product_path(product), params: { product: { name: product.name, price: "2000.25", position: 0 } }
    assert_redirected_to admin_products_path
    assert_equal BigDecimal("2000.25"), @company.reload.water_price_20l
    assert_equal BigDecimal("2000.25"), product.reload.price
    assert_equal BigDecimal("1000.50"), old_stop.reload.water_unit_price_20l
    Planning::MaterializeDayStops.new(company: @company, scheduled_date: date).call
    assert_equal BigDecimal("2000.25"), @company.stops.find_by!(scheduled_date: date).water_unit_price_20l
  end

  test "bulk preview and confirmation round decimals atomically and reject stale or invalid values" do
    first = @company.products.find_by!(historical_key: "water_20l")
    second = @company.products.create!(name: "Soda", price: 10, sale_unit: "unit")
    customer = @company.customers.create!(name: "Cliente", street: "Mitre", locality: @locality)
    old_stop = @company.stops.create!(customer: customer, scheduled_date: Date.current, water_unit_price_20l: 1000.50)
    post preview_prices_admin_products_path, params: { product_ids: [ first.id, second.id ], prices: { first.id => "1000.50", second.id => "10.01" }, percentage: "12.50" }
    assert_response :success
    assert_select "input[name='changes[#{second.id}][new_price]'][value='11.26']"
    patch update_prices_admin_products_path, params: { changes: { first.id => { old_price: "1000.50", new_price: "1125.56" }, second.id => { old_price: "10", new_price: "11.26" } } }
    assert_redirected_to admin_products_path
    assert_equal BigDecimal("1125.56"), @company.reload.water_price_20l
    assert_equal BigDecimal("1125.56"), first.reload.price
    assert_equal BigDecimal("11.26"), second.reload.price
    assert_equal BigDecimal("1000.50"), old_stop.reload.water_unit_price_20l
    patch update_prices_admin_products_path, params: { changes: { first.id => { old_price: "1125.56", new_price: "1300" }, second.id => { old_price: "10", new_price: "12" } } }
    assert_redirected_to prices_admin_products_path
    assert_equal BigDecimal("1125.56"), @company.reload.water_price_20l
    assert_equal BigDecimal("11.26"), second.reload.price
    post preview_prices_admin_products_path, params: { bulk_percentage: "-2" }
    assert_response :success
    assert_select "input[name='changes[#{second.id}][new_price]'][value='11.03']"
    patch update_prices_admin_products_path, params: { changes: { first.id => { old_price: "1125.56", new_price: "-1" } } }
    assert_redirected_to prices_admin_products_path
    assert_equal BigDecimal("1125.56"), first.reload.price
  end

  test "bulk changes reject manipulated fields and malformed structures atomically" do
    historical = @company.products.find_by!(historical_key: "water_20l")
    other = @company.products.create!(name: "Soda", price: 10)
    valid = { historical.id.to_s => { old_price: "1000.50", new_price: "1100" } }
    invalid_batches = [
      { other.id.to_s => { old_price: "10", new_price: "20", active: false } },
      { other.id.to_s => { old_price: "10", new_price: "20", company_id: @other.id } },
      { other.id.to_s => { old_price: "10", new_price: "20", historical_key: "water_20l" } },
      { other.id.to_s => { old_price: "10" } },
      { other.id.to_s => { old_price: "10", new_price: nil } },
      { other.id.to_s => { old_price: "10", new_price: true } },
      { other.id.to_s => { old_price: [ "10" ], new_price: "20" } },
      { other.id.to_s => { old_price: "10", new_price: { amount: "20" } } },
      { other.id.to_s => "20" },
      { "0" => { old_price: "10", new_price: "20" } },
      { "01" => { old_price: "10", new_price: "20" } },
      { "1e0" => { old_price: "10", new_price: "20" } },
      { "9223372036854775808" => { old_price: "10", new_price: "20" } }
    ]
    invalid_batches.each do |invalid|
      patch update_prices_admin_products_path, params: { changes: valid.merge(invalid) }, as: :json
      assert_redirected_to prices_admin_products_path
      assert_equal BigDecimal("1000.50"), historical.reload.price
      assert_equal BigDecimal("1000.50"), @company.reload.water_price_20l
      assert_equal 10, other.reload.price
      assert other.active?
      assert_equal @company.id, other.company_id
    end
    [ nil, "inválido", [ { old_price: "10", new_price: "20" } ], {} ].each do |invalid|
      patch update_prices_admin_products_path, params: { changes: invalid }, as: :json
      assert_redirected_to prices_admin_products_path
      assert_equal BigDecimal("1000.50"), historical.reload.price
    end
  end

  test "a foreign product in a bulk batch rolls back the company's changes" do
    historical = @company.products.find_by!(historical_key: "water_20l")
    foreign = @other.products.first
    patch update_prices_admin_products_path, params: { changes: {
      historical.id => { old_price: "1000.50", new_price: "1100" },
      foreign.id => { old_price: foreign.price.to_s, new_price: "200" }
    } }
    assert_response :not_found
    assert_equal BigDecimal("1000.50"), historical.reload.price
    assert_equal BigDecimal("1000.50"), @company.reload.water_price_20l
    assert_equal BigDecimal("100"), foreign.reload.price
  end

  test "bulk prices accept an unconfigured historical price" do
    @company.update!(water_12l_enabled: false, water_price_12l: nil)
    historical = @company.products.find_by!(historical_key: "water_12l")
    assert_nil historical.price
    patch update_prices_admin_products_path, params: { changes: { historical.id => { old_price: "", new_price: "800" } } }
    assert_redirected_to admin_products_path
    assert_equal 800, historical.reload.price
    assert_equal 800, @company.reload.water_price_12l
  end

  test "driver cannot change bulk prices" do
    historical = @company.products.find_by!(historical_key: "water_20l")
    driver = @company.users.create!(name: "Chofer", email_address: "catalog-bulk-driver@test.com", password: "password123", role: "driver")
    sign_in(driver)
    patch update_prices_admin_products_path, params: { changes: { historical.id => { old_price: "1000.50", new_price: "2000" } } }
    assert_response :redirect
    assert_equal BigDecimal("1000.50"), historical.reload.price
    assert_equal BigDecimal("1000.50"), @company.reload.water_price_20l
  end

  test "super admin and both historical products share prices" do
    @company.update!(depot_street: "Mitre", depot_locality: @locality)
    super_admin = User.create!(name: "Soporte", email_address: "catalog-super@test.com", password: "password123", role: "super_admin")
    sign_in(super_admin)
    patch super_admin_company_path(@company), params: { company: { water_price_20l: "1350.25", water_price_12l: "900.75" } }
    assert_redirected_to super_admin_companies_path
    assert_equal BigDecimal("1350.25"), @company.products.find_by!(historical_key: "water_20l").price
    assert_equal BigDecimal("900.75"), @company.products.find_by!(historical_key: "water_12l").price
    sign_in(@admin)
    historical = @company.products.find_by!(historical_key: "water_12l")
    patch admin_product_path(historical), params: { product: { name: historical.name, price: "950.55", position: 1 } }
    assert_redirected_to admin_products_path
    assert_equal BigDecimal("950.55"), @company.reload.water_price_12l
    assert_equal BigDecimal("950.55"), historical.reload.price
  end

  test "reject invalid amounts without creating a product" do
    post admin_products_path, params: { product: { name: "Soda", price: "-1", sale_unit: "unit", position: 0 } }
    assert_response :unprocessable_entity
    assert_not @company.products.exists?(name: "Soda")
    post admin_products_path, params: { product: { name: "Soda", price: "", sale_unit: "unit", position: 0 } }
    assert_response :unprocessable_entity
    post admin_products_path, params: { product: { name: "Soda", price: "1.001", sale_unit: "unit", position: 0 } }
    assert_response :unprocessable_entity
    post preview_prices_admin_products_path, params: { product_ids: [ @company.products.first.id ], prices: { @company.products.first.id => "2" }, percentage: "no" }
    assert_redirected_to prices_admin_products_path
  end

  test "product filters remain company scoped" do
    @company.products.create!(name: "Soda", price: 100)
    get admin_products_path, params: { q: "Soda" }
    assert_response :success
    assert_select "td", text: "Soda"
    assert_select "td", text: "Bidón de agua de 20 L", count: 0
  end

  test "restrict foreign products containers and historical changes" do
    foreign = @other.products.first
    get edit_admin_product_path(foreign)
    assert_response :not_found
    patch admin_product_path(foreign), params: { product: { name: "Invadido", price: 1 } }
    assert_response :not_found
    patch update_prices_admin_products_path, params: { changes: { foreign.id => { old_price: foreign.price, new_price: 1 } } }
    assert_response :not_found
    post admin_products_path, params: { product: { name: "Invadido", price: 1, returnable_container_type_id: @other.returnable_container_types.first.id } }
    assert_response :not_found
    historical = @company.products.find_by!(historical_key: "water_20l")
    patch admin_product_path(historical), params: { product: { name: historical.name, price: 1, active: false } }
    assert_redirected_to admin_products_path
    assert historical.reload.active?
    assert @company.reload.water_20l_enabled?
    patch admin_product_path(historical), params: { product: { name: historical.name, price: "1000.50", active: true } }
    assert historical.reload.active?
    assert_equal BigDecimal("1000.50"), @company.reload.water_price_20l
  end

  test "drawer forms configure products and returnable containers while preserving filters" do
    get new_admin_product_path(q: "Soda"), headers: { "Turbo-Frame" => "drawer" }
    assert_response :success
    assert_select "turbo-frame#drawer form"
    assert_select "input[name='product[name]']"
    assert_select "input[name='product[price]']"
    assert_select "select[name='product[sale_unit]']"
    assert_select "input[name='product[active]']", count: 0
    assert_select "input[name='product[position]']", count: 0
    assert_select "input[name='product[containers_per_unit]']"
    assert_select "select[name='product[returnable_container_type_id]']"
    assert_select "input[name='product[new_container_name]']"
    post admin_products_path, params: { q: "Soda", product: { name: "Soda", price: "150", sale_unit: "pack" } }
    assert_redirected_to admin_products_path(q: "Soda")
    product = @company.products.find_by!(name: "Soda")
    get edit_admin_product_path(product, q: "Soda"), headers: { "Turbo-Frame" => "drawer" }
    assert_select "input[name='q'][value='Soda']"
    patch admin_product_path(product), params: { q: "Soda", product: { name: "Soda", price: "175", active: "0" } }
    assert_redirected_to admin_products_path(q: "Soda")
    assert product.reload.active?
    get admin_products_path(q: "Soda")
    assert_select "td", text: "Soda"
    assert_select "td", text: "Bidón de agua de 20 L", count: 0
  end

  test "empty catalog invites the first product without sample data" do
    company = Company.create!(name: "Catálogo vacío", province_name: "Buenos Aires",
      business_type: "water_delivery", water_catalog_only: true, dynamic_delivery_enabled: true)
    admin = company.users.create!(name: "Admin vacío", email_address: "empty-catalog@test.com",
      password: "password123", role: "admin")
    sign_in(admin)
    get admin_products_path
    assert_response :success
    assert_select "h3", text: "Todavía no hay productos disponibles"
    assert_select "a", text: "Agregar producto"
    assert_equal 0, company.products.count
  end

  test "percentage preview affects all priced products and keeps past prices" do
    active = @company.products.create!(name: "Soda", price: 10)
    other = @company.products.create!(name: "Otra soda", price: 20)
    customer = @company.customers.create!(name: "Cliente", street: "Mitre", locality: @locality)
    stop = @company.stops.create!(customer: customer, scheduled_date: Date.current, water_unit_price_20l: 1000.50)
    post preview_prices_admin_products_path, params: { bulk_percentage: "-10" }, headers: { "Turbo-Frame" => "drawer" }
    assert_response :success
    assert_select "turbo-frame#drawer"
    assert_select "input[name='active_only']", count: 0
    assert_select "input[name='changes[#{active.id}][new_price]'][value='9.0']"
    assert_select "input[name='changes[#{other.id}][new_price]'][value='18.0']"
    patch update_prices_admin_products_path, params: { changes: {
      active.id => { old_price: "10", new_price: "9" },
      other.id => { old_price: "20", new_price: "18" },
      @company.products.find_by!(historical_key: "water_20l").id => { old_price: "1000.50", new_price: "900.45" }
    } }
    assert_redirected_to admin_products_path
    assert_equal 9, active.reload.price
    assert_equal 18, other.reload.price
    assert_equal BigDecimal("1000.50"), stop.reload.water_unit_price_20l
  end

  test "other profiles and drivers cannot access catalog" do
    general = Company.create!(name: "General", province_name: "Buenos Aires")
    admin = general.users.create!(name: "General", email_address: "catalog-general@test.com", password: "password123", role: "admin")
    sign_in(admin)
    get admin_products_path
    assert_response :not_found
    get "/admin/configuracion"
    assert_response :not_found
    driver = @company.users.create!(name: "Chofer", email_address: "catalog-driver@test.com", password: "password123", role: "driver")
    sign_in(driver)
    get admin_products_path
    assert_response :redirect
    post admin_products_path, params: { product: { name: "Soda", price: 10 } }
    assert_response :redirect
    assert_not @company.products.exists?(name: "Soda")
  end

  private

  def sign_in(user)
    delete session_path if cookies[:session_id].present?
    post session_path, params: { email_address: user.email_address, password: "password123" }
  end
end
