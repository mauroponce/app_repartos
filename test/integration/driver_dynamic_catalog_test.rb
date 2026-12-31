require "test_helper"

class DriverDynamicCatalogTest < ActionDispatch::IntegrationTest
  setup do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Contrato dinámico")
    @company = Company.create!(name: "Agua", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 1000, water_price_12l: 600)
    @driver = @company.users.create!(name: "Repartidor", email_address: "contract-driver@test.com", password: "Password123!", role: "driver")
    @customer = @company.customers.create!(name: "Cliente", street: "Mitre", locality: locality)
    @route = @company.delivery_routes.create!(scheduled_date: Date.current, driver: @driver, status: "published")
    @stop = @company.stops.create!(scheduled_date: Date.current, customer: @customer, delivery_route: @route,
      water_planned_20l: 1, water_planned_12l: 2, water_unit_price_20l: 900, water_unit_price_12l: 600)
    @p20 = @company.products.find_by!(historical_key: "water_20l")
    @p12 = @company.products.find_by!(historical_key: "water_12l")
    @type = @company.returnable_container_types.create!(name: "Sifón")
    @pack = @company.products.create!(name: "Soda pack", price: 800, sale_unit: "pack", returnable_container_type: @type)
    @customer.customer_products.create!(company: @company, product: @pack, special_price: 700, usual_quantity: 1)
    post session_path, params: { email_address: @driver.email_address, password: "Password123!" }
  end

  test "snapshot carries catalog prices and frozen prices without activating additional products" do
    StopProductLines::PrepareAdditional.call(@stop)
    @pack.update!(price: 999)
    get driver_today_path(date: Date.current), as: :json
    assert_response :success
    data = response.parsed_body.fetch("routes").first.fetch("stops").first.fetch("dynamic_catalog")
    assert_equal 3, data["contract_version"]
    assert_not data["additional_products_enabled"]
    historical = data["products"].find { |p| p["id"] == @p20.id }
    assert_equal "water_20l", historical["historical_key"]
    assert_equal "900.0", historical["unit_price"]
    assert_equal 1, historical["planned_quantity"]
    extra = data["products"].find { |p| p["id"] == @pack.id }
    assert_equal "800.0", extra["unit_price"]
    assert_equal 1, extra["containers_per_unit"]
    assert_equal 1, extra["planned_quantity"]
    assert extra["available_for_delivery"] # La cantidad prevista conserva su producto aun sin nuevas ventas espontáneas.
    container = data["container_types"].find { |c| c["id"] == @type.id }
    assert_equal "Sifón", container["name"]
    assert_not container.key?("quantity")
  end

  test "version three closes historical products at frozen prices once" do
    operation_id = SecureRandom.uuid
    params = close_params(operation_id)
    post driver_sync_operations_path, params: params, as: :json
    assert_response :success
    assert_equal "applied", response.parsed_body["status"]
    assert_equal 2100, @customer.water_account_entries.where(kind: "sale").sum(:amount)
    assert_equal [ 1, 2 ], [ @stop.reload.water_delivered_20l, @stop.water_delivered_12l ]
    post driver_sync_operations_path, params: params, as: :json
    assert_response :success
    assert response.parsed_body["idempotent_replay"]
    assert_equal [ 1, 2 ], @customer.water_container_movements.order(:id).pluck(:delta)
    assert_equal 1, @customer.water_account_entries.where(kind: "sale").count
  end

  test "price conflict preserves original operation for review" do
    params = close_params(SecureRandom.uuid)
    params[:payload][:product_lines][0][:unit_price] = "1000"
    post driver_sync_operations_path, params: params, as: :json
    assert_response :unprocessable_entity
    assert_equal "conflict", response.parsed_body["status"]
    assert_equal "1000", @company.sync_operations.find_by!(operation_id: params[:operation_id]).payload["product_lines"][0]["unit_price"]
    assert_equal "pending", @stop.reload.status
    assert_empty @customer.water_account_entries
  end

  test "additional and foreign products cannot be sold and mixed contracts are rejected" do
    foreign_company = Company.create!(name: "Otra", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 1, water_price_12l: 1)
    [ @pack.id, foreign_company.products.first.id ].each do |id|
      params = close_params(SecureRandom.uuid)
      params[:payload][:product_lines][0][:product_id] = id
      post driver_sync_operations_path, params: params, as: :json
      assert_response :unprocessable_entity
      assert_equal "rejected", response.parsed_body["status"]
    end
    params = close_params(SecureRandom.uuid)
    params[:payload][:water_delivered_20l] = 99
    post driver_sync_operations_path, params: params, as: :json
    assert_response :unprocessable_entity
    assert_equal "pending", @stop.reload.status
  end

  test "version three handles explicit returns and partial payments" do
    params = close_params(SecureRandom.uuid)
    params[:payload][:water_visit_version] = @stop.reload.water_visit_version
    params[:payload][:container_returns] = [ { container_type_id: @p20.returnable_container_type_id, quantity: 2 } ]
    params[:payload][:payments] = { cash: "500" }
    post driver_sync_operations_path, params: params, as: :json
    assert_response :success
    assert_equal 2, Water::VisitReturns.new(@company).for_stop(@stop.reload)[@p20.returnable_container_type_id]
    assert_equal 500, @customer.water_payments.sole.amount
    assert_equal 2100, @customer.water_account_entries.find_by!(kind: "sale").amount
  end

  test "rejects invalid identifiers and foreign containers" do
    params = close_params("not-a-uuid")
    post driver_sync_operations_path, params: params, as: :json
    assert_response :bad_request
    other = Company.create!(name: "Ajena", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 1, water_price_12l: 1)
    params = close_params(SecureRandom.uuid)
    params[:payload][:container_returns] = [ { container_type_id: other.returnable_container_types.first.id, quantity: 1 } ]
    post driver_sync_operations_path, params: params, as: :json
    assert_response :unprocessable_entity
    assert_equal "pending", @stop.reload.status
  end

  test "another driver cannot close the visit" do
    another = @company.users.create!(name: "Otro", email_address: "contract-other@test.com", password: "Password123!", role: "driver")
    delete session_path
    post session_path, params: { email_address: another.email_address, password: "Password123!" }
    post driver_sync_operations_path, params: close_params(SecureRandom.uuid), as: :json
    assert_response :unprocessable_entity
    assert_equal "rejected", response.parsed_body["status"]
    assert_equal "pending", @stop.reload.status
  end

  test "a different operation cannot repeat a confirmed close" do
    post driver_sync_operations_path, params: close_params(SecureRandom.uuid), as: :json
    assert_response :success
    post driver_sync_operations_path, params: close_params(SecureRandom.uuid), as: :json
    assert_response :unprocessable_entity
    assert_equal "conflict", response.parsed_body["status"]
    assert_equal 1, @customer.water_account_entries.where(kind: "sale").count
  end

  test "return without a sale records returned containers" do
    params = close_params(SecureRandom.uuid)
    params[:payload].merge!(water_visit_version: @stop.reload.water_visit_version, status: "no_purchase", product_lines: [],
      container_returns: [ { container_type_id: @p20.returnable_container_type_id, quantity: 2 } ])
    post driver_sync_operations_path, params: params, as: :json
    assert_response :success
    assert_equal 2, Water::VisitReturns.new(@company).for_stop(@stop.reload)[@p20.returnable_container_type_id]
    assert_empty @customer.water_account_entries.where(kind: "sale")
  end

  test "deshacer sin compra rápido reabre solo el cierre sin hechos comerciales" do
    source_id = SecureRandom.uuid
    params = close_params(source_id)
    params[:payload].merge!(status: "no_purchase", product_lines: [], quick_no_purchase: true)
    post driver_sync_operations_path, params: params, as: :json
    assert_response :success
    assert_equal "no_purchase", @stop.reload.status
    assert_equal 0, @stop.water_account_entries.count
    correction = DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: SecureRandom.uuid, action: "reopen_visit",
      payload: { stop_id: @stop.id, source_operation_id: source_id }
    }).call
    assert_equal "applied", correction.operation.status, correction.operation.error_message
    assert_equal "pending", @stop.reload.status
  end

  test "deshacer sin compra rechaza un cierre con devolución de envases" do
    source_id = SecureRandom.uuid
    params = close_params(source_id)
    params[:payload].merge!(status: "no_purchase", product_lines: [], quick_no_purchase: true,
      container_returns: [ { container_type_id: @p20.returnable_container_type_id, quantity: 1 } ])
    post driver_sync_operations_path, params: params, as: :json
    assert_response :success
    correction = DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: SecureRandom.uuid, action: "reopen_visit",
      payload: { stop_id: @stop.id, source_operation_id: source_id }
    }).call
    assert_equal "conflict", correction.operation.status
    assert_equal "no_purchase", @stop.reload.status
  end

  test "later general and special prices do not recalculate the visit" do
    params = close_params(SecureRandom.uuid)
    @company.update!(water_price_20l: 1500)
    @customer.customer_products.create!(company: @company, product: @p20, special_price: 750)
    post driver_sync_operations_path, params: params, as: :json
    assert_response :success
    assert_equal 2100, @customer.water_account_entries.find_by!(kind: "sale").amount
    assert_equal 900, @stop.reload.water_unit_price_20l
  end

  test "a changed visit preserves the offline payload for review" do
    params = close_params(SecureRandom.uuid)
    @stop.update!(notes: "Cambio desde administración")
    post driver_sync_operations_path, params: params, as: :json
    assert_response :unprocessable_entity
    operation = @company.sync_operations.find_by!(operation_id: params[:operation_id])
    assert_equal "conflict", operation.status
    assert_equal "900", operation.payload["product_lines"].first["unit_price"]
    assert_empty @customer.water_account_entries
    assert_empty @customer.water_container_movements
  end

  test "cambios de productos, asignación y estado no aplican una operación abierta" do
    cases = {
      products: -> { @stop.update!(water_planned_20l: 2) },
      assignment: -> { other = @company.users.create!(name: "Suplente", email_address: "replacement-#{SecureRandom.hex(4)}@test.com", password: "password123", role: "driver"); @route.update!(driver: other) },
      status: -> { @stop.update!(status: "visited", completed_at: Time.current, closed_by: @driver) }
    }
    cases.each do |kind, change|
      original = close_params(SecureRandom.uuid)
      change.call
      post driver_sync_operations_path, params: original, as: :json
      assert_response :unprocessable_entity, kind
      assert_includes %w[conflict rejected], response.parsed_body["status"], kind
      assert_empty @customer.water_account_entries, kind
      @route.update!(driver: @driver) if kind == :assignment
      @stop.update!(status: "pending", completed_at: nil, closed_by: nil) if kind == :status
    end
  end

  test "solo ventas rechaza cobros y devoluciones en visitas" do
    @company.update!(driver_operation_mode: "sale_only")
    payment = close_params(SecureRandom.uuid)
    payment[:payload][:payments] = { cash: "500" }
    post driver_sync_operations_path, params: payment, as: :json
    assert_response :unprocessable_entity
    assert_equal "rejected", response.parsed_body["status"]
    returns = close_params(SecureRandom.uuid)
    returns[:payload][:container_returns] = [ { container_type_id: @p20.returnable_container_type_id, quantity: 1 } ]
    post driver_sync_operations_path, params: returns, as: :json
    assert_response :unprocessable_entity
    assert_equal "rejected", response.parsed_body["status"]
    assert_equal "pending", @stop.reload.status
  end

  test "una operación histórica previa sigue disponible después de activar la empresa" do
    version = @stop.water_visit_version
    @company.update!(dynamic_delivery_enabled: true)
    get driver_today_path(date: Date.current), as: :json
    assert_not response.parsed_body.fetch("routes").first.fetch("stops").first.fetch("dynamic_catalog")["additional_products_enabled"]
    payload = { payload_version: 2, stop_id: @stop.id, water_visit_version: version, status: "delivered",
      water_delivered_20l: 1, water_delivered_12l: 2, payments: {} }
    post driver_sync_operations_path, params: { operation_id: SecureRandom.uuid, action_type: "close_stop", payload: payload }, as: :json
    assert_equal "applied", response.parsed_body["status"], response.parsed_body.to_s
    assert_equal 2100, @customer.water_account_entries.find_by!(kind: "sale").amount
  end

  test "la activación no está disponible para empresas de reparto general" do
    general = Company.create!(name: "General", province_name: "Buenos Aires", business_type: "general_delivery")
    assert_not general.dynamic_delivery_enabled?
    general.dynamic_delivery_enabled = true
    assert_not general.valid?
  end

  private

  def close_params(id)
    { operation_id: id, action_type: "close_stop", payload: { payload_version: 3, stop_id: @stop.id,
      water_visit_version: @stop.water_visit_version, status: "delivered", payments: {},
      product_lines: [ { product_id: @p20.id, delivered_quantity: 1, pending_quantity: 0, unit_price: "900" },
        { product_id: @p12.id, delivered_quantity: 2, pending_quantity: 0, unit_price: "600" } ], container_returns: [] } }
  end
end
