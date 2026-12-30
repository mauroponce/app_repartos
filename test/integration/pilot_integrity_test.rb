require "test_helper"

class PilotIntegrityTest < ActionDispatch::IntegrationTest
  setup do
    @locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Banfield",
      latitude: -34.74, longitude: -58.39)
    @company = Company.create!(name: "Piloto", province_name: "Buenos Aires", use_vehicles: true)
    @admin = @company.users.create!(name: "Admin", email_address: "pilot-admin@test.com", password: "Password123!", role: "admin")
    @driver = @company.users.create!(name: "Chofer", email_address: "pilot-driver@test.com", password: "Password123!", role: "driver")
    @vehicle = @company.vehicles.create!(name: "Fiorino", vehicle_type: "van", status: "active")
    @customer = @company.customers.create!(name: "Comercio", street: "Maipú", street_number: "100",
      locality: @locality, latitude: -34.74, longitude: -58.39, location_status: "confirmed")
    @route = @company.delivery_routes.create!(scheduled_date: Date.current, driver: @driver, vehicle: @vehicle)
    @stop = @company.stops.create!(scheduled_date: Date.current, delivery_route: @route, customer: @customer)
    post session_path, params: { email_address: @admin.email_address, password: "Password123!" }
  end

  test "availability rejects unconfirmed pin but does not require a vehicle" do
    @customer.update!(location_status: "needs_review")
    Planning::RefreshRoutes.call(routes: [ @route ])
    assert_equal "draft", @route.reload.status
    assert_includes @route.publication_errors, "Revisá ubicaciones sin confirmar"

    @customer.update!(location_status: "confirmed")
    @route.update!(vehicle: nil)
    Planning::RefreshRoutes.call(routes: [ @route ])
    assert_equal "published", @route.reload.status
  end

  test "availability rejects another route with same driver" do
    @route.update!(status: "published")
    other_customer = @company.customers.create!(name: "Otro", street: "Mitre", locality: @locality,
      latitude: -34.75, longitude: -58.38, location_status: "confirmed")
    other_route = @company.delivery_routes.create!(scheduled_date: Date.current, driver: @driver, vehicle: @vehicle)
    @company.stops.create!(scheduled_date: Date.current, delivery_route: other_route, customer: other_customer)
    Planning::RefreshRoutes.call(routes: [ other_route ])
    assert_equal "draft", other_route.reload.status
    assert_includes other_route.publication_errors, "El repartidor ya tiene otro recorrido"
  end

  test "cross-date assignment and closed stop mutation are rejected" do
    next_route = @company.delivery_routes.create!(scheduled_date: Date.tomorrow, driver: @driver, vehicle: @vehicle)
    patch assign_admin_stop_path(@stop), params: { assign_target: "route:#{next_route.id}" }
    assert_equal @route.id, @stop.reload.delivery_route_id

    @stop.update!(status: "delivered", completed_at: Time.current, collected_amount: 2000, payment_method: "cash")
    patch assign_admin_stop_path(@stop), params: { assign_target: "route:#{next_route.id}" }
    assert_equal @route.id, @stop.reload.delivery_route_id
    assert_equal "delivered", @stop.status
    assert_equal 2000, @stop.collected_amount.to_i
  end

  test "bulk assignment rejects the entire lot when one visit is closed" do
    other_customer = @company.customers.create!(name: "Segundo", street: "Mitre", locality: @locality)
    other_stop = @company.stops.create!(scheduled_date: Date.current, customer: other_customer,
      delivery_route: @route)
    target = @company.delivery_routes.create!(scheduled_date: Date.current, driver: @driver, vehicle: @vehicle)
    @stop.update!(status: "delivered", completed_at: Time.current, collected_amount: 1000, payment_method: "cash")
    patch bulk_assign_admin_stops_path, params: {
      date: Date.current, assign_target: "route:#{target.id}", stop_ids: [ @stop.id, other_stop.id ]
    }
    assert_equal @route.id, @stop.reload.delivery_route_id
    assert_equal @route.id, other_stop.reload.delivery_route_id
    assert_equal "delivered", @stop.status
    assert_equal 1000, @stop.collected_amount.to_i
  end

  test "admin correction preserves original values in route event" do
    @stop.update!(status: "delivered", completed_at: Time.current, collected_amount: 2000, payment_method: "cash")
    patch correct_admin_stop_path(@stop), params: { status: "not_delivered", failure_reason: "rejected",
      collected_amount: "0", reason: "El chofer informó cierre equivocado" }
    assert_redirected_to admin_tracking_path(date: Date.current)
    assert_equal "not_delivered", @stop.reload.status
    event = @route.delivery_route_events.find_by!(kind: "stop_corrected")
    assert_equal "delivered", event.metadata.dig("before", "status")
    assert_equal "not_delivered", event.metadata.dig("after", "status")
    assert_equal @admin.id, event.actor_id
  end

  test "admin correction rejects collected amount without payment method" do
    @stop.update!(status: "delivered", completed_at: Time.current, amount_to_collect: 1000)
    patch correct_admin_stop_path(@stop), params: {
      status: "delivered", reason: "Corrección del cobro informado", collected_amount: "500",
      payment_method: ""
    }
    assert_nil @stop.reload.collected_amount
    assert_equal 0, @route.delivery_route_events.where(kind: "stop_corrected").count
    assert_includes flash[:alert], "medio de pago"
  end

  test "manual partial visit cannot be corrected while its retry is pending" do
    @route.update!(status: "published")
    cause = @company.incident_causes.find_by!(code: "short")
    incident = Incidents::ReportIncident.new(company: @company, actor: @admin, params: {
      delivery_route_id: @route.id, stop_id: @stop.id, outcome: "partial",
      incident_cause_id: cause.id, pending_packages_count: 1
    }).call
    assert incident.success?, incident.error
    retry_result = Incidents::RescheduleStop.new(incident: incident.incident, actor: @admin,
      target_date: Date.tomorrow).call
    assert retry_result.success?, retry_result.error

    patch correct_admin_stop_path(@stop), params: {
      status: "delivered", reason: "Corrección de visita manual", collected_amount: "0"
    }
    assert_equal "partially_delivered", @stop.reload.status
    assert_includes flash[:alert], "Conciliá"
  end
end
