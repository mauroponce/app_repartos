require "test_helper"
require_relative "../test_helpers/workflow_test_helper"
require "vips"

class IncidentV4ReportTest < ActiveSupport::TestCase
  include WorkflowTestHelper

  setup do
    @company, @driver = companies(:one), users(:driver)
    @order = workflow_order(rows: [ { description: "Agua", unit: "box", quantity: 5 }, { description: "Gaseosa", unit: "box", quantity: 3 } ])
    @order.update!(package_count: 8)
    @run = workflow_plan([ @order ])
    @visit = @order.reload.visit
    IncidentCause.ensure_defaults!(@company)
  end

  test "partial result and cause report are atomic and replay exactly once" do
    cause = @company.incident_causes.find_by!(name: "Producto dañado")
    items = @visit.delivery_items.order(:id).map { |item| { id: item.id, delivered_quantity: item.description == "Agua" ? 2 : 3 } }
    data = { delivery_run_id: @run.id, visit_id: @visit.id, cause_id: cause.id, cause_token: cause.offline_token,
      outcome: "partial", description: "Envase abierto", occurred_at: Time.current.iso8601,
      proof: DriverWorkSnapshot.issue(user: @driver, visit: @visit), items: items }
    operation_id = SecureRandom.uuid
    assert_difference [ "Incident.count", "WorkflowCommand.count" ], 1 do
      first = IncidentRecorder.report_v4(user: @driver, operation_id: operation_id, attributes: data)
      assert_equal first, IncidentRecorder.report_v4(user: @driver, operation_id: operation_id, attributes: data)
    end
    incident = @company.incidents.sole
    assert_equal "Producto dañado", incident.display_cause
    assert_equal "partial", incident.outcome
    assert_equal 3, incident.pending_packages
    assert_equal [ 2, 3 ], @visit.delivery_items.order(:id).pluck(:delivered_quantity).map(&:to_i)
    assert_equal "completed", @visit.reload.status
    assert_equal "partial", @order.reload.fulfillment_result
  end

  test "invalid partial quantity does not save result, incident, or command" do
    cause = @company.incident_causes.find_by!(name: "Producto dañado")
    data = { delivery_run_id: @run.id, visit_id: @visit.id, cause_id: cause.id, cause_token: cause.offline_token,
      outcome: "partial", description: "No", occurred_at: Time.current.iso8601, proof: DriverWorkSnapshot.issue(user: @driver, visit: @visit),
      items: @visit.delivery_items.order(:id).map { |item| { id: item.id, delivered_quantity: item.planned_quantity } } }
    assert_raises(ArgumentError) { IncidentRecorder.report_v4(user: @driver, operation_id: SecureRandom.uuid, attributes: data) }
    assert @visit.reload.pending?
    assert_empty @company.incidents
    assert_empty @company.workflow_commands
  end

  test "administrator can record a verified partial result and incident atomically" do
    cause = @company.incident_causes.find_by!(name: "Producto dañado")
    rows = @visit.delivery_items.order(:id).map { |item| { id: item.id, delivered_quantity: item.description == "Agua" ? 2 : 3 } }
    values = { delivery_run_id: @run.id, visit_id: @visit.id, cause_id: cause.id,
      outcome: "partial", description: "Envase abierto confirmado por teléfono", items: rows }
    operation = SecureRandom.uuid
    first = IncidentRecorder.report_manual_v4(user: users(:one), operation_id: operation, attributes: values)
    assert_equal first, IncidentRecorder.report_manual_v4(user: users(:one), operation_id: operation, attributes: values)
    incident = @company.incidents.find(first.fetch("incident_id"))
    assert_equal users(:one), incident.reporter
    assert_equal "partial", incident.outcome
    assert_equal 3, incident.pending_packages
    assert_equal users(:one), @visit.reload.confirmed_by
    assert_equal [ 2, 3 ], @visit.delivery_items.order(:id).pluck(:delivered_quantity).map(&:to_i)
    assert_equal "partial", @order.reload.fulfillment_result
  end

  test "administrator photo is validated by content and stored privately with the incident" do
    cause = @company.incident_causes.find_by!(name: "Avería del vehículo")
    png = Vips::Image.black(2, 2).write_to_buffer(".png")
    result = IncidentRecorder.report_manual_v4(user: users(:one), operation_id: SecureRandom.uuid,
      attributes: { delivery_run_id: @run.id, cause_id: cause.id, description: "Vehículo detenido" },
      photos: [ StringIO.new(png) ])
    photo = @company.incident_photos.find(result.fetch("attachment_ids").sole)
    assert_equal result.fetch("incident_id"), photo.incident_id
    assert photo.file.attached?
    assert_equal "image/jpeg", photo.file.blob.content_type
    assert_equal "\xFF\xD8".b, photo.file.download.byteslice(0, 2)
  end

  test "pending notice keeps visit pending and closes after a later success" do
    cause = @company.incident_causes.find_by!(name: "No se puede ingresar")
    data = { delivery_run_id: @run.id, visit_id: @visit.id, cause_id: cause.id, cause_token: cause.offline_token,
      outcome: "pending_notice", description: "Entrada lateral", occurred_at: Time.current.iso8601,
      proof: DriverWorkSnapshot.issue(user: @driver, visit: @visit) }
    IncidentRecorder.report_v4(user: @driver, operation_id: SecureRandom.uuid, attributes: data)
    incident = @company.incidents.sole
    assert @visit.reload.pending?
    workflow_finish(@visit, quantities: [ 5, 3 ])
    assert_equal "resolved", incident.reload.status
    assert_equal 1, incident.workflow_events.where(action: "visit_confirmed").count
  end

  test "failed visit without merchandise records no invented package balance" do
    order = @company.delivery_orders.create!(customer: @company.customers.active.first,
      scheduled_date: @company.local_date, operation_kind: "visit", package_count: 0, load_units: 0)
    run = workflow_plan([ order ])
    visit = order.reload.visit
    cause = @company.incident_causes.find_by!(name: "Local cerrado")
    result = IncidentRecorder.report_v4(user: @driver, operation_id: SecureRandom.uuid, attributes: {
      delivery_run_id: run.id, visit_id: visit.id, cause_id: cause.id, cause_token: cause.offline_token,
      outcome: "failed", description: "El local estaba cerrado", occurred_at: Time.current.iso8601,
      proof: DriverWorkSnapshot.issue(user: @driver, visit: visit) })
    incident = @company.incidents.find(result.fetch("incident_id"))
    assert_equal "closed", visit.reload.status
    assert_nil incident.pending_packages
    assert_equal "failed", incident.outcome
    assert_empty visit.delivery_items
  end

  test "publishing a same day retry preserves original attempt and only loads the balance" do
    zone = Time.find_zone!(@company.time_zone)
    travel_to zone.local(@company.local_date.year, @company.local_date.month, @company.local_date.day, 10, 18) do
      cause = @company.incident_causes.create!(group: "goods", name: "Envase abierto", position: 5,
        priority: "normal", comment_required: true)
      vehicle = @company.vehicles.create!(name: "Renault Kangoo", kind: "van", status: "active", package_capacity: 80)
      @run.update!(vehicle: vehicle)
      items = @visit.delivery_items.order(:id).map { |item| { id: item.id, delivered_quantity: item.description == "Agua" ? 2 : 3 } }
      IncidentRecorder.report_v4(user: @driver, operation_id: SecureRandom.uuid, attributes: {
        delivery_run_id: @run.id, visit_id: @visit.id, cause_id: cause.id, cause_token: cause.offline_token,
        outcome: "partial", description: "Envase abierto", occurred_at: Time.current.iso8601,
        proof: DriverWorkSnapshot.issue(user: @driver, visit: @visit), items: items })
      incident = @company.incidents.sole
      original = @visit.reload.attributes
      operation = SecureRandom.uuid
      assert_equal "Envase abierto", incident.display_cause
      data = { version: incident.lock_version, date: @company.local_date.iso8601, departure: "12:00",
        driver_id: @driver.id, vehicle_id: vehicle.id }
      first = IncidentRetryPublisher.call(user: users(:one), incident_id: incident.id, operation_id: operation, attributes: data)
      assert_equal first, IncidentRetryPublisher.call(user: users(:one), incident_id: incident.id, operation_id: operation, attributes: data)
      retry_run = @company.delivery_runs.find(first.fetch("delivery_run_id"))
      assert retry_run.published_for_follow_up?
      assert_equal vehicle, retry_run.vehicle
      assert_equal 1, retry_run.visits.count
      assert_equal [ [ "Agua", 3 ] ], retry_run.visits.sole.delivery_items.pluck(:description, :planned_quantity).map { |name, quantity| [ name, quantity.to_i ] }
      assert_equal 3, retry_run.delivery_orders.sole.package_count
      assert_equal original, @visit.reload.attributes
      assert_equal "partial", @order.reload.fulfillment_result
      assert_raises(WorkflowCommands::Conflict) do
        IncidentRetryPublisher.call(user: users(:one), incident_id: incident.id, operation_id: SecureRandom.uuid, attributes: data)
      end
      retry_visit = retry_run.visits.sole
      workflow_finish(retry_visit, quantities: [ 3 ])
      assert_equal "resolved", incident.reload.status
      assert_equal "partial", @order.reload.fulfillment_result
      assert_equal "full", retry_run.delivery_orders.sole.reload.fulfillment_result
    end
  end

  test "unknown physical packages remain unknown when capacity control is off" do
    @company.update!(vehicles_enabled: false, capacity_control_enabled: false)
    cause = @company.incident_causes.find_by!(name: "Local cerrado")
    IncidentRecorder.report_v4(user: @driver, operation_id: SecureRandom.uuid, attributes: {
      delivery_run_id: @run.id, visit_id: @visit.id, cause_id: cause.id, cause_token: cause.offline_token,
      outcome: "failed", description: "Cerrado", occurred_at: Time.current.iso8601,
      proof: DriverWorkSnapshot.issue(user: @driver, visit: @visit) })
    incident = @company.incidents.sole
    assert_nil incident.pending_packages
    next_date = @company.local_date + 1
    result = IncidentRetryPublisher.call(user: users(:one), incident_id: incident.id, operation_id: SecureRandom.uuid,
      attributes: { version: incident.lock_version, date: next_date.iso8601, departure: "12:00", driver_id: @driver.id })
    retry_order = @company.delivery_runs.find(result.fetch("delivery_run_id")).delivery_orders.sole
    assert_nil retry_order.package_count
    assert_equal 8, @order.reload.package_count
  end

  test "retry preview applies publication rules without creating an order or route" do
    cause = @company.incident_causes.find_by!(name: "Producto dañado")
    rows = @visit.delivery_items.order(:id).map { |item| { id: item.id, delivered_quantity: item.description == "Agua" ? 2 : 3 } }
    IncidentRecorder.report_v4(user: @driver, operation_id: SecureRandom.uuid, attributes: {
      delivery_run_id: @run.id, visit_id: @visit.id, cause_id: cause.id, cause_token: cause.offline_token,
      outcome: "partial", description: "Envase abierto", occurred_at: Time.current.iso8601,
      proof: DriverWorkSnapshot.issue(user: @driver, visit: @visit), items: rows })
    incident = @company.incidents.sole
    values = { version: incident.lock_version, date: (@company.local_date + 1).iso8601,
      departure: "12:00", driver_id: @driver.id }
    assert_no_difference [ "DeliveryRun.count", "DeliveryOrder.count" ] do
      result = IncidentRetryPublisher.preview(user: users(:one), incident_id: incident.id, attributes: values)
      assert_equal 3, result.fetch(:package_count)
      assert_equal "12:00", result.fetch(:departure)
    end
  end

  test "retry preview rejects a load above the assigned vehicle package capacity" do
    @company.update!(vehicles_enabled: true, capacity_control_enabled: true)
    vehicle = @company.vehicles.create!(name: "Kangoo 80", kind: "van", status: "active", package_capacity: 80)
    cause = @company.incident_causes.find_by!(name: "Producto dañado")
    rows = @visit.delivery_items.order(:id).map { |item| { id: item.id, delivered_quantity: item.description == "Agua" ? 2 : 3 } }
    IncidentRecorder.report_v4(user: @driver, operation_id: SecureRandom.uuid, attributes: {
      delivery_run_id: @run.id, visit_id: @visit.id, cause_id: cause.id, cause_token: cause.offline_token,
      outcome: "partial", description: "Envase abierto", occurred_at: Time.current.iso8601,
      proof: DriverWorkSnapshot.issue(user: @driver, visit: @visit), items: rows })
    incident = @company.incidents.sole
    values = { version: incident.lock_version, date: (@company.local_date + 1).iso8601,
      departure: "12:00", driver_id: @driver.id, vehicle_id: vehicle.id, pending_packages: 120 }
    error = assert_raises(ArgumentError) do
      IncidentRetryPublisher.preview(user: users(:one), incident_id: incident.id, attributes: values)
    end
    assert_includes error.message, "capacity_exceeded"
    assert_nil incident.reload.retry_delivery_run_id
  end

  test "a route problem blocks its vehicle without failing remaining visits and resolution releases the block" do
    vehicle = @company.vehicles.create!(name: "Kangoo de prueba", kind: "van", status: "active")
    @run.update!(vehicle: vehicle)
    cause = @company.incident_causes.find_by!(name: "Avería del vehículo")
    result = IncidentRecorder.report_v4(user: @driver, operation_id: SecureRandom.uuid, attributes: {
      delivery_run_id: @run.id, cause_id: cause.id, cause_token: cause.offline_token,
      outcome: "route_problem", vehicle_blocked: true, description: "Motor detenido", occurred_at: Time.current.iso8601,
      run_proof: DriverWorkSnapshot.issue_run(user: @driver, run: @run.reload) })
    incident = @company.incidents.find(result.fetch("incident_id"))
    assert incident.vehicle_blocked?
    assert @visit.reload.pending?
    assert_raises(DriverVisitRecorder::Conflict) do
      DriverVisitRecorder.call(user: @driver, visit_id: @visit.id, offline_proof: DriverWorkSnapshot.read(DriverWorkSnapshot.issue(user: @driver, visit: @visit)),
        attributes: { status: "completed", items: @visit.delivery_items.map { |item| { id: item.id, delivered_quantity: item.planned_quantity } } })
    end
    WorkflowActions.new(users(:one)).incident_action(id: incident.id, operation_id: SecureRandom.uuid,
      attributes: { version: incident.lock_version, action: "resolve", message: "Vehículo revisado" })
    assert_equal "resolved", incident.reload.status
    assert @visit.reload.pending?
  end
end
