require "test_helper"

class PastDayResolutionsTest < ActionDispatch::IntegrationTest
  setup do
    travel_to Time.utc(2027, 1, 2, 15)
    @yesterday = Date.new(2027, 1, 1)
    @today = Date.new(2027, 1, 2)
    @tomorrow = Date.new(2027, 1, 3)
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Lomas de Zamora", latitude: -34.76, longitude: -58.40)
    @company = Company.create!(name: "Distribuidora", province_name: "Buenos Aires")
    @admin = @company.users.create!(name: "Admin", email_address: "admin-pasado@test.local", password: "password123", role: "admin")
    @driver = @company.users.create!(name: "Repartidor", email_address: "driver-pasado@test.local", password: "password123", role: "driver")
    @customer = @company.customers.create!(name: "Cliente", street: "Laprida", street_number: "123", locality: locality)
    @route = @company.delivery_routes.create!(scheduled_date: @yesterday, driver: @driver, status: "draft", departure_time: "08:00")
    @stop = @company.stops.create!(scheduled_date: @yesterday, delivery_route: @route, customer: @customer,
      position: 1, status: "pending", notes: "Traer bidones")
    sign_in_as(@admin)
  end

  teardown { travel_back }

  test "past, current and future days show the appropriate state and historical alert" do
    get admin_planning_path(date: @yesterday)
    assert_response :success
    assert_select "#repartos-indicators", text: /Pendientes sin resolver/
    assert_select "#tracking-stop-#{@stop.id}", text: /No realizada/
    assert_select "a", text: /Resolver pendientes/

    get admin_planning_path(date: @today)
    assert_response :success
    assert_select "a", text: "Revisar pendientes"
    get admin_planning_path(date: @tomorrow)
    assert_response :success
    assert_select "#repartos-indicators", text: /Sin visitas programadas/

    get admin_planning_path(history: "pending")
    assert_response :success
    assert_select "h1", text: "Visitas de jornadas anteriores"
  end

  test "past operational mutations are blocked in backend" do
    get edit_admin_stop_path(@stop)
    assert_redirected_to admin_planning_path(date: @yesterday)
    patch admin_stop_path(@stop), params: { stop: { notes: "Modificada" } }
    assert_redirected_to admin_planning_path(date: @yesterday)
    patch assign_admin_stop_path(@stop), params: { assign_target: "" }
    assert_redirected_to admin_planning_path(date: @yesterday)
    patch move_admin_stop_path(@stop), params: { direction: "down" }
    assert_redirected_to admin_planning_path(date: @yesterday)
    assert_equal "Traer bidones", @stop.reload.notes
  end

  test "rescheduling preserves source and creates one linked target" do
    assert_difference -> { @company.stops.count } => 1, -> { StopResolution.count } => 1 do
      post resolve_past_admin_stop_path(@stop), params: { kind: "rescheduled", target_date: @today, target_driver_id: @driver.id }
    end
    assert_response :see_other
    target = @stop.reload.resolution.target_stop
    assert_equal "rescheduled", @stop.status
    assert_equal @yesterday, @stop.scheduled_date
    assert_equal @today, target.scheduled_date
    assert_equal "Traer bidones", target.notes
    assert_equal @driver.id, target.delivery_route.driver_id
    assert_equal @admin.id, @stop.resolution.resolved_by_id

    assert_no_difference -> { @company.stops.count } do
      post resolve_past_admin_stop_path(@stop), params: { kind: "rescheduled", target_date: @today }
    end
    assert_equal target.id, @stop.reload.resolution.target_stop_id
  end

  test "omission records a reason without touching future visits" do
    future = @company.stops.create!(scheduled_date: @tomorrow, customer: @customer, status: "pending")
    post resolve_past_admin_stop_path(@stop), params: { kind: "skipped", reason: "Cliente inactivo" }
    assert_response :see_other
    assert_equal "skipped", @stop.reload.status
    assert_equal "Cliente inactivo", @stop.resolution.reason
    assert_equal "pending", future.reload.status
    get admin_planning_path(date: @yesterday)
    assert_select "#repartos-indicators", text: /Finalizada/
    get admin_planning_path(date: @today)
    assert_select "a", text: "Revisar pendientes", count: 0
  end

  test "bulk resolution is atomic and tenant scoped" do
    customer2 = @company.customers.create!(name: "Otro", street: "Boedo", locality: @customer.locality)
    stop2 = @company.stops.create!(scheduled_date: @yesterday, customer: customer2, status: "pending")
    post bulk_resolve_past_admin_stops_path, params: { stop_ids: [ @stop.id, stop2.id ], kind: "rescheduled", target_date: @today }
    assert_response :see_other
    assert_equal 2, StopResolution.where(original_stop_id: [ @stop.id, stop2.id ]).count
    assert_equal @today, @stop.reload.resolution.target_stop.scheduled_date
    assert_equal @today, stop2.reload.resolution.target_stop.scheduled_date

    other = Company.create!(name: "Otra", province_name: "Buenos Aires")
    other_customer = other.customers.create!(name: "Ajeno", street: "Boedo", locality: @customer.locality)
    other_stop = other.stops.create!(scheduled_date: @yesterday, customer: other_customer, status: "pending")
    assert_no_difference -> { StopResolution.count } do
      post bulk_resolve_past_admin_stops_path, params: { stop_ids: [ other_stop.id ], kind: "skipped", reason: "Problema operativo" }
    end
    assert_equal "pending", other_stop.reload.status
  end

  test "existing visit requires an explicit compatible link" do
    existing = @company.stops.create!(scheduled_date: @today, customer: @customer, status: "pending")
    assert_no_difference -> { @company.stops.count } do
      post resolve_past_admin_stop_path(@stop), params: { kind: "rescheduled", target_date: @today }
    end
    assert_equal "pending", @stop.reload.status
    post resolve_past_admin_stop_path(@stop), params: { kind: "rescheduled", target_date: @today, link_existing_stop_id: existing.id }
    assert_equal "rescheduled", @stop.reload.status
    assert_equal existing.id, @stop.resolution.target_stop_id
  end

  test "successive reschedules keep the chain and recurrence unchanged" do
    next_friday = Date.new(2027, 1, 8)
    schedule = @customer.customer_schedules.create!(company: @company, weekday: 5, starts_on: @yesterday, interval_weeks: 1)
    @stop.update!(customer_schedule: schedule)
    post resolve_past_admin_stop_path(@stop), params: { kind: "rescheduled", target_date: @today }
    target = @stop.reload.resolution.target_stop
    assert_nil target.customer_schedule_id
    assert_equal schedule.id, @stop.customer_schedule_id

    travel_to Time.utc(2027, 1, 3, 15)
    post resolve_past_admin_stop_path(target), params: { kind: "rescheduled", target_date: next_friday, link_existing_stop_id: "scheduled" }
    assert_equal "rescheduled", target.reload.status
    final_stop = target.resolution.target_stop
    assert_equal schedule.id, final_stop.customer_schedule_id
    assert_equal @stop.id, target.source_resolutions.first.original_stop_id
    assert_equal target.id, final_stop.source_resolutions.first.original_stop_id
    assert_equal 1, @company.stops.where(scheduled_date: next_friday, customer_id: @customer.id).count
  end

  test "inactive customers, unavailable drivers and invalid dates do not mutate history" do
    @customer.update!(active: false)
    post resolve_past_admin_stop_path(@stop), params: { kind: "rescheduled", target_date: @today }
    assert_equal "pending", @stop.reload.status
    @customer.update!(active: true)
    @driver.update!(active: false)
    post resolve_past_admin_stop_path(@stop), params: { kind: "rescheduled", target_date: @today, target_driver_id: @driver.id }
    assert_equal "pending", @stop.reload.status
    post resolve_past_admin_stop_path(@stop), params: { kind: "rescheduled", target_date: @yesterday }
    assert_equal "pending", @stop.reload.status
    assert_equal 0, StopResolution.count
  end

  test "late driver closure conflicts after administrative resolution" do
    @route.update!(status: "published")
    post resolve_past_admin_stop_path(@stop), params: { kind: "skipped", reason: "Problema operativo" }
    delete session_path
    sign_in_as(@driver)
    post driver_sync_operations_path, params: {
      operation_id: SecureRandom.uuid, action_type: "close_stop",
      client_recorded_at: Time.utc(2027, 1, 1, 15).iso8601,
      payload: { stop_id: @stop.id, status: "delivered", collected_amount: 0 }
    }, as: :json
    assert_response :unprocessable_entity
    assert_equal "conflict", response.parsed_body["status"]
    assert_equal "skipped", @stop.reload.status
  end

  test "bulk omission records every motive and rejects mixed stale selections atomically" do
    customer2 = @company.customers.create!(name: "Otro", street: "Boedo", locality: @customer.locality)
    stop2 = @company.stops.create!(scheduled_date: @yesterday, customer: customer2, status: "pending")
    post preview_past_resolutions_admin_stops_path, params: { stop_ids: [ @stop.id, stop2.id ], kind: "skipped", reason: "Problema operativo" }
    assert_response :success
    assert_select "button", text: /Confirmar 2 visitas/
    post bulk_resolve_past_admin_stops_path, params: { stop_ids: [ @stop.id, stop2.id ], kind: "skipped", reason: "Problema operativo" }
    assert_equal %w[skipped skipped], [ @stop.reload.status, stop2.reload.status ]
    assert_equal [ "Problema operativo" ], StopResolution.where(original_stop_id: [ @stop.id, stop2.id ]).distinct.pluck(:reason)

    stop3 = @company.stops.create!(scheduled_date: @yesterday, customer: @customer, status: "pending")
    assert_no_difference -> { StopResolution.count } do
      post bulk_resolve_past_admin_stops_path, params: { stop_ids: [ @stop.id, stop3.id ], kind: "skipped", reason: "Otro motivo" }
    end
    assert_equal "pending", stop3.reload.status
  end

  test "completed historical stop cannot be edited or omitted" do
    @stop.update!(status: "delivered", completed_at: Time.utc(2027, 1, 1, 15))
    patch admin_stop_path(@stop), params: { stop: { notes: "Borrar historia" } }
    assert_redirected_to admin_planning_path(date: @yesterday)
    post resolve_past_admin_stop_path(@stop), params: { kind: "skipped", reason: "Otro motivo" }
    assert_equal "delivered", @stop.reload.status
    assert_nil @stop.resolution
  end

  test "historical planned address remains visible after customer address changes" do
    original_address = @stop.visit_address
    @customer.update!(street: "Nueva calle", street_number: "456")
    assert_equal original_address, @stop.reload.visit_address
    post resolve_past_admin_stop_path(@stop), params: { kind: "skipped", reason: "Problema operativo" }
    assert_equal original_address, @stop.reload.visit_address
  end

  test "a carried remito remains visible in the original visit" do
    delivery = @company.deliveries.create!(customer: @customer, stop: @stop,
      scheduled_date: @yesterday, external_code: "REM-123", packages_count: 1)
    post resolve_past_admin_stop_path(@stop), params: { kind: "rescheduled", target_date: @today }
    assert_equal @stop.reload.resolution.target_stop_id, delivery.reload.stop_id
    assert_equal [ delivery.id ], @stop.attempted_deliveries.pluck(:id)

    get admin_stop_path(@stop)
    assert_response :success
    assert_select "#drawer", text: /Entregas vinculadas a esta visita.*REM-123/m
  end

  test "company operational date prevents early historical resolution at UTC midnight" do
    travel_to Time.utc(2027, 1, 2, 1)
    get admin_planning_path(date: @yesterday)
    assert_response :success
    assert_select "#tracking-stop-#{@stop.id}", text: /No realizada/, count: 0
    post resolve_past_admin_stop_path(@stop), params: { kind: "skipped", reason: "Otro motivo" }
    assert_equal "pending", @stop.reload.status
  end

  test "water reprogramming carries planned quantities without recording a sale" do
    water = Company.create!(name: "Agua", province_name: "Buenos Aires", business_type: "water_delivery",
      dynamic_delivery_enabled: true, water_price_20l: 5000, water_price_12l: 3000)
    admin = water.users.create!(name: "Admin Agua", email_address: "admin-agua-pasado@test.local", password: "password123", role: "admin")
    customer = water.customers.create!(name: "Agua cliente", street: "Boedo", locality: @customer.locality)
    route = water.delivery_routes.create!(scheduled_date: @yesterday, status: "draft")
    product = water.products.create!(name: "Soda", price: 1800)
    original = water.stops.create!(scheduled_date: @yesterday, customer: customer, delivery_route: route,
      water_planned_20l: 2, water_unit_price_20l: 5000, water_unit_price_12l: 3000)
    original.stop_product_lines.create!(company: water, product: product, product_name: "Soda", sale_unit: product.sale_unit,
      planned_quantity: 3, unit_price: 1800, operational: false)

    result = Planning::ResolvePastStops.new(company: water, actor: admin, stop_ids: [ original.id ],
      kind: "rescheduled", target_date: @today).call
    assert result.success?, result.error
    target = result.targets.first
    assert_equal 2, target.water_planned_20l
    assert_equal 3, target.stop_product_lines.find_by!(product: product).planned_quantity
    assert_equal 0, target.stop_product_lines.sum(:delivered_quantity)
    assert_equal 0, water.water_account_entries.count
    assert_equal "rescheduled", original.reload.status
  end

  test "historical compliance counts only visits completed on the original date" do
    @company.stops.create!(scheduled_date: @yesterday, customer: @customer, status: "delivered",
      completed_at: Time.utc(2027, 1, 1, 15))
    @company.stops.create!(scheduled_date: @yesterday, customer: @customer, status: "delivered",
      completed_at: Time.utc(2027, 1, 2, 15))
    get admin_planning_path(date: @yesterday)
    assert_response :success
    assert_select "#repartos-indicators", text: /Completadas en la jornada.*1/m
    assert_select "#repartos-indicators", text: /33%/
  end

  private

  def sign_in_as(user)
    post session_path, params: { email_address: user.email_address, password: "password123" }
  end
end
