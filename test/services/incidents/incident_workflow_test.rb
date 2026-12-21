require "test_helper"

class Incidents::IncidentWorkflowTest < ActiveSupport::TestCase
  setup do
    @loc = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Banfield", latitude: -34.7437, longitude: -58.3901)
    @company = Company.create!(name: "Distribuidora Sur", province_name: "Buenos Aires")
    @admin = @company.users.create!(name: "Laura Admin", email_address: "laura@test.com", password: "password123", role: "admin")
    @driver_a = @company.users.create!(name: "Camila Acosta", email_address: "camila@test.com", password: "password123", role: "driver")
    @driver_b = @company.users.create!(name: "Lucas Giménez", email_address: "lucas@test.com", password: "password123", role: "driver")
    @vehicle = @company.vehicles.create!(name: "Mercedes-Benz Sprinter", license_plate: "AC 793 LS", vehicle_type: "van", capacity_packages: 120)
    @customer = @company.customers.create!(name: "Almacén Sol", street: "Italia", street_number: "130", locality: @loc)
    @date = Date.new(2026, 12, 17)
    @route = @company.delivery_routes.create!(
      scheduled_date: @date,
      driver: @driver_a,
      vehicle: @vehicle,
      status: "published"
    )
    @stop = @company.stops.create!(
      scheduled_date: @date,
      delivery_route: @route,
      customer: @customer,
      packages_count: 10,
      merchandise_summary: "10 cajas harina",
      amount_to_collect: 50000
    )
  end

  test "company seeds default causes and incident preserves reporter and driver snapshots after reassignment" do
    assert_equal IncidentCause::DEFAULT_CAUSES.size, @company.incident_causes.count

    closed_cause = @company.incident_causes.find_by!(code: "closed")
    res = Incidents::ReportIncident.new(
      company: @company,
      actor: @admin,
      params: {
        delivery_route_id: @route.id,
        stop_id: @stop.id,
        outcome: "not_delivered",
        incident_cause_id: closed_cause.id,
        notes: "Vuelven a las 16 hs"
      }
    ).call

    assert res.success?, res.error
    incident = res.incident
    assert_equal "Laura Admin", incident.reported_by_name
    assert_equal "Camila Acosta", incident.driver_name
    assert_equal "not_delivered", @stop.reload.status

    Planning::ReassignDriver.new(delivery_route: @route, new_driver: @driver_b, actor: @admin).call

    assert_equal @driver_b.id, @route.reload.driver_id
    assert_equal "Camila Acosta", incident.reload.driver_name
    change_event = @route.delivery_route_events.find_by(kind: "driver_changed")
    assert_not_nil change_event
    assert_includes change_event.description, "Camila Acosta"
    assert_includes change_event.description, "Lucas Giménez"
  end

  test "partial delivery creates pending balance stop on reschedule and resolves when retry is delivered" do
    short_cause = @company.incident_causes.find_by!(code: "short")
    res = Incidents::ReportIncident.new(
      company: @company,
      actor: @driver_a,
      params: {
        delivery_route_id: @route.id,
        stop_id: @stop.id,
        outcome: "partial",
        incident_cause_id: short_cause.id,
        delivered_packages_count: 8,
        pending_packages_count: 2,
        pending_merchandise_summary: "2 cajas harina"
      }
    ).call

    assert res.success?, res.error
    incident = res.incident
    assert_equal "partially_delivered", @stop.reload.status

    retry_date = @date + 1.day
    resched = Incidents::RescheduleStop.new(
      incident: incident,
      actor: @admin,
      target_date: retry_date,
      target_driver_id: @driver_b.id
    ).call

    assert resched.success?, resched.error
    retry_stop = resched.stop
    assert_equal 2, retry_stop.packages_count
    assert_equal "2 cajas harina", retry_stop.merchandise_summary
    assert_equal "in_progress", incident.reload.status

    retry_stop.delivery_route.update!(status: "published")
    DriverSync::ProcessOperation.new(
      user: @driver_b,
      params: {
        operation_id: SecureRandom.uuid,
        action: "close_stop",
        payload: { stop_id: retry_stop.id, status: "delivered" }
      }
    ).call

    assert_equal "resolved", incident.reload.status
  end

  test "incidencia de visita fallida conserva la entrega al crear un reintento" do
    delivery = @company.deliveries.create!(customer: @customer, stop: @stop,
      scheduled_date: @date, external_code: "INC-1", remito_number: "R-INC-1", packages_count: 10)
    cause = @company.incident_causes.find_by!(code: "closed")
    result = Incidents::ReportIncident.new(company: @company, actor: @driver_a, params: {
      delivery_route_id: @route.id, stop_id: @stop.id, outcome: "not_delivered",
      incident_cause_id: cause.id
    }).call
    assert result.success?, result.error
    retry_result = Incidents::RescheduleStop.new(incident: result.incident, actor: @admin,
      target_date: @date + 1, target_driver_id: @driver_b.id).call
    assert retry_result.success?, retry_result.error
    assert_equal retry_result.stop.id, delivery.reload.stop_id
    assert_equal [ @stop.id, retry_result.stop.id ], delivery.visits_in_order.pluck(:id)
    assert_equal "R-INC-1", retry_result.stop.deliveries.first.remito_number
    assert_equal "rescheduled", @stop.reload.status
  end

  test "incidencia parcial con entrega identificada no presume qué remito falta" do
    delivery = @company.deliveries.create!(customer: @customer, stop: @stop,
      scheduled_date: @date, external_code: "INC-PARCIAL", remito_number: "R-PARCIAL", packages_count: 10)
    cause = @company.incident_causes.find_by!(code: "short")
    result = Incidents::ReportIncident.new(company: @company, actor: @driver_a, params: {
      delivery_route_id: @route.id, stop_id: @stop.id, outcome: "partial",
      incident_cause_id: cause.id, delivered_packages_count: 8, pending_packages_count: 2
    }).call
    assert result.success?, result.error
    retry_result = Incidents::RescheduleStop.new(incident: result.incident, actor: @admin,
      target_date: @date + 1).call
    assert_not retry_result.success?
    assert_match(/conciliación/, retry_result.error)
    assert_equal @stop.id, delivery.reload.stop_id
    assert_equal 1, delivery.delivery_attempts.count
    assert_nil result.incident.reload.rescheduled_stop_id
  end

  test "route incident with vehicle_blocked marks urgent and blocks vehicle until resolved" do
    vehicle_cause = @company.incident_causes.find_by!(code: "delay")
    res = Incidents::ReportIncident.new(
      company: @company,
      actor: @driver_a,
      params: {
        delivery_route_id: @route.id,
        incident_cause_id: vehicle_cause.id,
        vehicle_blocked: "1",
        notes: "Falla mecánica"
      }
    ).call

    assert res.success?, res.error
    assert res.incident.urgent?
    assert @vehicle.blocked_by_incident_on?(@date)

    res.incident.update!(status: "resolved", resolved_at: Time.current)
    assert_not @vehicle.blocked_by_incident_on?(@date)
  end

  test "prioritized incidents can be listed with joined stop and customer records" do
    cause = @company.incident_causes.find_by!(code: "closed")
    result = Incidents::ReportIncident.new(
      company: @company,
      actor: @admin,
      params: {
        delivery_route_id: @route.id,
        stop_id: @stop.id,
        outcome: "not_delivered",
        incident_cause_id: cause.id
      }
    ).call

    assert result.success?, result.error
    incidents_scope = @company.incidents.left_joins(stop: :customer)
    assert_equal({ "open" => 1 }, incidents_scope.group("incidents.status").count)
    incidents = incidents_scope.where(incidents: { status: "open" }).prioritized.to_a

    assert_equal [ result.incident ], incidents
  end
end
