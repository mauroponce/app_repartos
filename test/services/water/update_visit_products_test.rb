require "test_helper"

class Water::UpdateVisitProductsTest < ActionDispatch::IntegrationTest
  setup do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Productos Visita")
    @company = Company.create!(name: "Agua Visitas", province_name: "Buenos Aires",
      business_type: "water_delivery", water_catalog_only: true, dynamic_delivery_enabled: true)
    @admin = @company.users.create!(name: "Admin", email_address: "visit-products-admin@test.com",
      password: "password123", role: "admin")
    driver = @company.users.create!(name: "Repartidor", email_address: "visit-products-driver@test.com",
      password: "password123", role: "driver")
    customer = @company.customers.create!(name: "Cliente", street: "Mitre", street_number: "123", locality: locality)
    route = @company.delivery_routes.create!(scheduled_date: Date.current, driver: driver, status: "published")
    @stop = @company.stops.create!(scheduled_date: Date.current, customer: customer, delivery_route: route)
    @water = @company.products.create!(name: "Bidón", price: 5000)
    @soda = @company.products.create!(name: "Soda", price: 1500)
    @stop.stop_product_lines.create!(company: @company, product: @water, product_name: @water.name,
      sale_unit: @water.sale_unit, planned_quantity: 2, unit_price: @water.price,
      container_snapshot_known: true)
    post session_path, params: { email_address: @admin.email_address, password: "password123" }
  end

  test "detail panel edits this visit's products without changing customer habits" do
    get admin_stop_path(@stop), headers: { "Turbo-Frame" => "drawer" }
    assert_response :success
    assert_select "select[name='visit_products[][product_id]']", count: 2
    assert_select "input[name='visit_products[][quantity]'][value='2']"
    assert_select "a", text: "Editar parada", count: 0

    patch update_products_admin_stop_path(@stop), params: { water_visit_version: @stop.water_visit_version,
      visit_products: [ { product_id: @water.id, quantity: 1 }, { product_id: @soda.id, quantity: 3 } ] }
    assert_response :see_other
    assert_equal({ @water.id => 1, @soda.id => 3 }, @stop.stop_product_lines.reload.index_by(&:product_id).transform_values(&:planned_quantity))
    assert_equal "manual", @stop.reload.water_plan_source
    assert_equal 0, @stop.customer.customer_products.count
  end

  test "detail panel saves visit fields and products together" do
    other_driver = @company.users.create!(name: "Otra repartidora", email_address: "other-visit-driver@test.com",
      password: "password123", role: "driver")
    other_route = @company.delivery_routes.create!(scheduled_date: Date.current, driver: other_driver, status: "published")

    patch admin_stop_path(@stop), params: { detail_form: "1", visit_products_present: "1",
      water_visit_version: @stop.water_visit_version,
      stop: { delivery_route_id: other_route.id, notes: "Tocar timbre", time_window_mode: "preferred", preferred_time: "10:30" },
      visit_products: [ { product_id: @water.id, quantity: 1 }, { product_id: @soda.id, quantity: 3 } ] }

    assert_response :redirect
    assert_equal "Cambios guardados.", flash[:notice]
    assert_equal other_route.id, @stop.reload.delivery_route_id
    assert_equal "Tocar timbre", @stop.notes
    assert_equal "preferred", @stop.time_window_mode
    assert_equal({ @water.id => 1, @soda.id => 3 }, @stop.stop_product_lines.reload.index_by(&:product_id).transform_values(&:planned_quantity))
  end

  test "invalid product keeps the rest of the visit unchanged" do
    patch admin_stop_path(@stop), params: { detail_form: "1", visit_products_present: "1",
      water_visit_version: @stop.water_visit_version,
      stop: { notes: "No debe guardarse", delivery_route_id: @stop.delivery_route_id },
      visit_products: [ { product_id: @water.id, quantity: 0 } ] }, headers: { "Turbo-Frame" => "drawer" }

    assert_response :unprocessable_entity
    assert_select "h2", text: "Detalle de visita"
    assert_nil @stop.reload.notes
    assert_equal 2, @stop.stop_product_lines.first!.reload.planned_quantity
  end

  test "rejects a stale edit without changing products" do
    version = @stop.water_visit_version
    @stop.update!(notes: "Cambio reciente")

    patch update_products_admin_stop_path(@stop), params: { water_visit_version: version,
      visit_products: [ { product_id: @water.id, quantity: 5 } ] }

    assert_response :see_other
    assert_includes flash[:alert], "La visita cambió"
    assert_equal 2, @stop.stop_product_lines.first!.reload.planned_quantity
  end

  test "removing a row clears its forecast but keeps its historical line" do
    patch update_products_admin_stop_path(@stop), params: { water_visit_version: @stop.water_visit_version }

    assert_response :see_other
    assert_equal 0, @stop.stop_product_lines.first!.reload.planned_quantity
    assert_equal 1, @stop.stop_product_lines.count
  end

  test "rejects malformed product rows without clearing the visit" do
    patch update_products_admin_stop_path(@stop), params: { water_visit_version: @stop.water_visit_version,
      visit_products: "inválido" }

    assert_response :see_other
    assert_includes flash[:alert], "productos válidos"
    assert_equal 2, @stop.stop_product_lines.first!.reload.planned_quantity
  end

  test "incident panel does not include the visit product editor" do
    get new_admin_incident_path(delivery_route_id: @stop.delivery_route_id, stop_id: @stop.id), headers: { "Turbo-Frame" => "drawer" }

    assert_response :success
    assert_select "select[name='visit_products[][product_id]']", count: 0
  end

  test "updates legacy bidons through the visit snapshot" do
    company = Company.create!(name: "Agua Histórica", province_name: "Buenos Aires",
      business_type: "water_delivery", water_price_20l: 5000, water_price_12l: 3000)
    admin = company.users.create!(name: "Admin", email_address: "legacy-products-admin@test.com",
      password: "password123", role: "admin")
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Visita Histórica")
    customer = company.customers.create!(name: "Cliente", street: "Mitre", locality: locality)
    route = company.delivery_routes.create!(scheduled_date: Date.current, status: "published")
    stop = company.stops.create!(scheduled_date: Date.current, customer: customer, delivery_route: route,
      water_planned_20l: 2, water_unit_price_20l: 5000, water_unit_price_12l: 3000)
    water = company.products.find_by!(historical_key: "water_20l")

    changed = Water::UpdateVisitProducts.new(company: company, stop: stop, actor: admin,
      version: stop.water_visit_version, rows: [ { product_id: water.id, quantity: 1 } ]).call

    assert changed
    assert_equal 1, stop.reload.water_planned_20l
    assert_equal 5000, stop.amount_to_collect
    assert_equal 1, stop.stop_product_lines.find_by!(product: water).planned_quantity
  end
end
