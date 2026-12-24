require "test_helper"

class DriverDateNavigationTest < ActionDispatch::IntegrationTest
  setup do
    @locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Fechas PWA")
    @company = Company.create!(name: "Fechas", province_name: "Buenos Aires")
    @driver = @company.users.create!(name: "Repartidora", email_address: "fechas-driver@test.com", password: "password123", role: "driver")
    @other = @company.users.create!(name: "Otro", email_address: "fechas-other@test.com", password: "password123", role: "driver")
    @customer = @company.customers.create!(name: "Cliente fechas", street: "Mitre", locality: @locality)
    post session_path, params: { email_address: @driver.email_address, password: "password123" }
  end

  test "consulta jornadas publicadas propias y devuelve vacío para otras fechas" do
    past = create_route(Date.current - 1)
    future = create_route(Date.current + 1)
    create_route(Date.current + 1, driver: @other)
    create_route(Date.current + 1, status: "draft")

    [ past, future ].each do |route|
      get driver_today_path(date: route.scheduled_date), as: :json
      assert_response :success
      assert_equal [ route.id ], response.parsed_body.fetch("routes").pluck("id")
      assert_equal Date.current.iso8601, response.parsed_body.fetch("operational_date")
      assert_equal @company.time_zone, response.parsed_body.fetch("time_zone")
    end
    get driver_today_path(date: Date.current + 2), as: :json
    assert_empty response.parsed_body.fetch("routes")
    get driver_today_path, as: :json
    assert_equal Date.current.iso8601, response.parsed_body.fetch("date")
  end

  test "el servidor rechaza acciones futuras aunque el dispositivo declare otra fecha" do
    route = create_route(Date.current + 1)
    stop = @company.stops.create!(customer: @customer, delivery_route: route, scheduled_date: route.scheduled_date)
    [ [ "start_route", { delivery_route_id: route.id } ], [ "finish_route", { delivery_route_id: route.id } ],
      [ "close_stop", { stop_id: stop.id, status: "delivered" } ] ].each do |action, payload|
      post driver_sync_operations_path, params: { operation_id: SecureRandom.uuid, action_type: action,
        client_recorded_at: 2.days.ago.iso8601, payload: payload }, as: :json
      assert_response :unprocessable_entity
      assert_match "todavía no comenzó", response.parsed_body.fetch("error_message")
    end
    assert_equal "published", route.reload.status
    assert_equal "pending", stop.reload.status
  end

  test "una operación offline anterior se acepta al sincronizar y su repetición es idempotente" do
    route = create_route(Date.current - 1)
    stop = @company.stops.create!(customer: @customer, delivery_route: route, scheduled_date: route.scheduled_date)
    operation_id = SecureRandom.uuid
    2.times do |attempt|
      post driver_sync_operations_path, params: { operation_id: operation_id, action_type: "close_stop",
        client_recorded_at: 1.day.ago.iso8601, payload: { stop_id: stop.id, status: "delivered" } }, as: :json
      assert_response :success
      assert_equal(attempt == 1, response.parsed_body.fetch("idempotent_replay"))
    end
    assert_equal "delivered", stop.reload.status
    assert_equal 1, @company.sync_operations.where(operation_id: operation_id).count
    post driver_sync_operations_path, params: { operation_id: SecureRandom.uuid, action_type: "close_stop",
      payload: { stop_id: stop.id, status: "not_delivered" } }, as: :json
    assert_response :unprocessable_entity
    assert_equal "delivered", stop.reload.status
  end

  test "usa la fecha de la empresa cuando UTC ya cambió de día" do
    travel_to Time.utc(2026, 12, 25, 2, 30) do
      get driver_today_path, as: :json
      assert_equal "2026-12-24", response.parsed_body.fetch("date")
      route = create_route(Date.new(2026, 12, 25))
      post driver_sync_operations_path, params: { operation_id: SecureRandom.uuid, action_type: "start_route",
        client_recorded_at: Time.utc(2026, 12, 26).iso8601, payload: { delivery_route_id: route.id } }, as: :json
      assert_response :unprocessable_entity
      assert_equal "published", route.reload.status
    end
  end

  private

  def create_route(date, driver: @driver, status: "published")
    @company.delivery_routes.create!(scheduled_date: date, driver: driver, status: status)
  end
end
