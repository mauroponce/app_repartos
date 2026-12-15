require "test_helper"

class PlanningPreparationsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @company = companies(:one)
    @date = @company.local_date + 1
    @order = @company.delivery_orders.create!(customer: customers(:one), scheduled_date: @date,
      delivery_order_items_attributes: [ { description: "Caja", unit: "box", quantity: 3 } ])
    @visit = @company.delivery_orders.create!(customer: customers(:one), scheduled_date: @date, operation_kind: "visit", load_units: 0)
    @key = SecureRandom.uuid
    sign_in_as users(:one)
  end

  test "split saves two drafts atomically and replays without duplicate visits" do
    @company.update!(vehicles_enabled: true, capacity_control_enabled: true, reload_minutes: 15,
      depot_latitude: -34.7583, depot_longitude: -58.4148)
    @order.update!(package_count: 4)
    other_customer = @company.customers.create!(name: "Segunda parada", address: "Calle 200", city: "Adrogué")
    other_order = @company.delivery_orders.create!(customer: other_customer, scheduled_date: @date,
      package_count: 3, delivery_order_items_attributes: [ { description: "Caja", unit: "box", quantity: 3 } ])
    vehicle = @company.vehicles.create!(name: "Utilitario", kind: "van", package_capacity: 5)
    segments = [ { generation_key: SecureRandom.uuid, departure: "08:00", order_ids: [ @order.id ] },
      { generation_key: SecureRandom.uuid, departure: "09:00", order_ids: [ other_order.id ] } ]
    request = { date: @date.iso8601, delivery_run: { driver_id: users(:driver).id, vehicle_id: vehicle.id }, segments: segments }

    assert_difference -> { @company.delivery_runs.count }, 2 do
      post daily_planning_split_preparation_path, params: request, as: :json
      assert_response :success
    end
    run_ids = response.parsed_body.fetch("run_ids")
    assert_equal 2, run_ids.uniq.size
    assert_equal [ @order.id, other_order.id ].sort, @company.delivery_orders.where(id: [ @order.id, other_order.id ]).pluck(:id).sort
    assert_equal 2, @company.visits.where(delivery_run_id: run_ids).count
    assert @company.delivery_runs.where(id: run_ids).all?(&:draft?)

    assert_no_difference -> { @company.delivery_runs.count } do
      post daily_planning_split_preparation_path, params: request, as: :json
      assert_response :success
    end
    assert_equal run_ids, response.parsed_body.fetch("run_ids")
    assert_equal 2, @company.visits.where(delivery_run_id: run_ids).count
  end

  test "split rolls back every draft when a later turn fails" do
    @company.update!(vehicles_enabled: true, capacity_control_enabled: true, reload_minutes: 15,
      depot_latitude: -34.7583, depot_longitude: -58.4148)
    @order.update!(package_count: 4)
    vehicle = @company.vehicles.create!(name: "Utilitario", kind: "van", package_capacity: 5)
    request = { date: @date.iso8601, delivery_run: { driver_id: users(:driver).id, vehicle_id: vehicle.id },
      segments: [ { generation_key: SecureRandom.uuid, departure: "08:00", order_ids: [ @order.id ] },
        { generation_key: SecureRandom.uuid, departure: "09:00", order_ids: [ 999_999_999 ] } ] }
    assert_no_difference -> { @company.delivery_runs.count } do
      post daily_planning_split_preparation_path, params: request, as: :json
      assert_response :conflict
    end
    assert_nil @order.reload.visit_id
  end

  test "save persists the whole preparation once including grouped visit and delivery without publication" do
    2.times do
      post daily_planning_save_preparation_path, params: payload, as: :json
      assert_response :success
    end
    run = @company.delivery_runs.find_by!(generation_key: @key)
    assert run.draft?
    assert_nil run.driver
    assert_equal 1, run.visits.count
    assert_equal [ @order.id, @visit.id ].sort, run.delivery_orders.pluck(:id).sort
    assert_nil run.route_publication
    assert_equal 1, @company.delivery_runs.where(generation_key: @key).count
  end

  test "retry cannot overwrite a saved preparation with different contents" do
    post daily_planning_save_preparation_path, params: payload, as: :json
    assert_response :success
    post daily_planning_save_preparation_path, params: payload.merge(order_ids: [ @order.id ]), as: :json
    assert_response :conflict
    assert_equal 2, @company.delivery_runs.find_by!(generation_key: @key).delivery_orders.count
  end

  test "editing a draft cancels an earlier automatic publication without publishing the new preparation" do
    post daily_planning_save_preparation_path, params: payload, as: :json
    run = @company.delivery_runs.find(response.parsed_body.fetch("run_id"))
    publication = @company.route_publications.create!(delivery_run: run, requested_by: users(:one), state: "pending")
    post daily_planning_save_preparation_path, params: payload.merge(run_id: run.id, run_revision: run.updated_at.iso8601(6),
      delivery_run: payload[:delivery_run].merge(planning_departure: "10:00")), as: :json
    assert_response :success
    assert_equal "manual", publication.reload.state
    assert run.reload.draft?
    assert_equal "10:00", run.planning_departure
    assert_not run.published_for_follow_up?
  end

  test "save removes one grouped order without cancelling it and rejects a stale concurrent edit" do
    post daily_planning_save_preparation_path, params: payload, as: :json
    run = @company.delivery_runs.find(response.parsed_body.fetch("run_id"))
    revision = run.updated_at.iso8601(6)
    request = payload.merge(run_id: run.id, run_revision: revision, order_ids: [ @order.id ])
    post daily_planning_save_preparation_path, params: request, as: :json
    assert_response :success
    assert_nil @visit.reload.visit_id
    assert @visit.pending?
    assert_equal 1, run.visits.count
    post daily_planning_save_preparation_path, params: request.merge(delivery_run: request[:delivery_run].merge(name: "Otra sesión")), as: :json
    assert_response :conflict
    assert_not_equal "Otra sesión", run.reload.name
  end

  test "save rejects a consumed order and rolls back settings and other selected orders" do
    post daily_planning_save_preparation_path, params: payload, as: :json
    run = @company.delivery_runs.find(response.parsed_body.fetch("run_id"))
    another = @company.delivery_runs.new(name: "Otra", scheduled_date: @date, status: :draft)
    extra = @company.delivery_orders.create!(customer: customers(:one), scheduled_date: @date, operation_kind: "visit", load_units: 0)
    DeliveryRunPlanner.call(company: @company, delivery_run: another, order_ids: [ extra.id ])
    post daily_planning_save_preparation_path, params: payload.merge(run_id: run.id, run_revision: run.updated_at.iso8601(6), order_ids: [ @order.id, extra.id ], delivery_run: payload[:delivery_run].merge(name: "No guardar")), as: :json
    assert_response :conflict
    assert_not_equal "No guardar", run.reload.name
    assert_equal run.id, @visit.reload.delivery_run.id
  end

  test "all orders survive the 100 stop limit and compatible records do not consume separate stops" do
    100.times do |index|
      customer = @company.customers.create!(name: "Límite #{index}", address: "Calle #{index}", city: "Adrogué")
      @company.delivery_orders.create!(customer: customer, scheduled_date: @date, operation_kind: "visit", load_units: 0)
    end
    ids = @company.delivery_orders.where(scheduled_date: @date).pluck(:id)
    assert_no_difference -> { @company.delivery_runs.count } do
      post daily_planning_save_preparation_path, params: payload.merge(order_ids: ids), as: :json
      assert_response :conflict
      assert_match "101 paradas", response.parsed_body.fetch("error")
    end
    assert_equal 102, @company.delivery_orders.where(id: ids, visit_id: nil).count
    post daily_planning_save_preparation_path, params: payload.merge(order_ids: ids - [ ids.last ]), as: :json
    assert_response :success
    run = @company.delivery_runs.find(response.parsed_body.fetch("run_id"))
    assert_equal 100, run.visits.count
    assert_equal 101, run.delivery_orders.count
  end

  test "foreign orders drivers vehicles past dates and missing idempotency keys are rejected" do
    foreign = companies(:two).delivery_orders.create!(customer: customers(:other_company), scheduled_date: @date, operation_kind: "visit", load_units: 0)
    [ payload.merge(order_ids: [ foreign.id ]), payload.merge(order_ids: [ "#{@order.id}x" ]), payload.merge(generation_key: "invalid"), payload.merge(date: @company.local_date - 1),
      payload.merge(delivery_run: payload[:delivery_run].merge(driver_id: users(:other_driver).id)) ].each do |request|
      assert_no_difference -> { @company.delivery_runs.count } do
        post daily_planning_save_preparation_path, params: request, as: :json
        assert_response :conflict
      end
    end
    sign_in_as users(:driver)
    post daily_planning_save_preparation_path, params: payload, as: :json
    assert_response :forbidden
  end

  test "location confirmation checks geography tenant and revision and preserves historical address" do
    customer = customers(:one)
    revision = customer.updated_at.iso8601(6)
    address = @order.customer_address
    patch daily_planning_locate_path(customer_id: customer.id), params: { customer_revision: revision, latitude: -34.8, longitude: -58.4 }, as: :json
    assert_response :success
    assert_equal address, @order.reload.customer_address
    assert_equal "manual", customer.reload.location_verification
    patch daily_planning_locate_path(customer_id: customer.id), params: { customer_revision: revision, latitude: -34.81, longitude: -58.4 }, as: :json
    assert_response :conflict
    patch daily_planning_locate_path(customer_id: customer.id), params: { customer_revision: customer.updated_at.iso8601(6), latitude: 0, longitude: 0 }, as: :json
    assert_response :conflict
    assert_equal(-34.8, customer.reload.latitude.to_f)
    patch daily_planning_locate_path(customer_id: customers(:other_company).id), params: { customer_revision: revision, latitude: -34.8, longitude: -58.4 }, as: :json
    assert_response :conflict
  end

  private

  def payload
    { date: @date.iso8601, generation_key: @key, order_ids: [ @order.id, @visit.id ], delivery_run: {
      name: "", driver_id: "", vehicle_id: "", planning_departure: "09:15", routing_origin: "open", routing_return_to_depot: false } }
  end
end
