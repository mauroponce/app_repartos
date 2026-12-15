require "test_helper"
require_relative "../test_helpers/workflow_test_helper"

class IncidentAlertsTest < ActiveSupport::TestCase
  include WorkflowTestHelper

  test "six evidenced conditions create one alert each without changing visit results or cascading" do
    company = companies(:one)
    zone = ActiveSupport::TimeZone[company.time_zone]
    day = company.local_date
    travel_to zone.local(day.year, day.month, day.day, 10, 35) do
      order = workflow_order(rows: [ { description: "Agua", unit: "box", quantity: 5 } ])
      run = workflow_plan([ order ])
      visit = order.reload.visit
      order.update_columns(time_preference: "window", window_start: "09:00", window_end: "10:00")
      run.update_columns(status: "in_progress", planning_departure: "09:00", declared_started_at: zone.local(day.year, day.month, day.day, 9, 17))
      visit.update_columns(arrived_at: zone.local(day.year, day.month, day.day, 9, 55))
      driver = users(:driver)
      driver.update_columns(last_work_sync_at: zone.local(day.year, day.month, day.day, 10, 15),
        location_sharing_enabled: true, location_consent_id: SecureRandom.uuid, location_activated_at: 1.hour.ago)
      original = company.incidents.create!(source_key: "manual:alert-source", source: "manual", kind: "other",
        description: "Necesita decisión", driver: driver, delivery_run: run, visit: visit, customer: visit.customer,
        created_at: zone.local(day.year, day.month, day.day, 9, 40))
      run = company.delivery_runs.includes(visits: [ :customer, :delivery_orders, :delivery_schedule ]).find(run.id)
      company.driver_locations.create!(user: driver, latitude: -34.7, longitude: -58.4, accuracy: 20,
        captured_at: 1.minute.ago, sharing: true,
        eta_data: { run_id: run.id, signature: OperationsEta.signature(run), calculated_at: 1.minute.ago.iso8601,
          stops: [ { visit_id: visit.id, arrival_at: 15.minutes.from_now.iso8601 } ] })
      IncidentAlerts.evaluate_company(company)
      assert_equal %w[late_departure long_stop sync_gap unattended window], company.incidents.where(outcome: "automatic").map { |item| item.context.fetch("alert_condition") }.sort
      IncidentAlerts.evaluate_company(company)
      assert_equal 5, company.incidents.where(outcome: "automatic").count
      run.update_columns(status: "completed", declared_finished_at: Time.current)
      assert_difference "Incident.count", 1 do
        IncidentAlerts.evaluate_company(company)
      end
      IncidentAlerts.evaluate_company(company)
      assert_equal 6, company.incidents.where(outcome: "automatic").count
      assert_equal "pending", visit.reload.status
      assert_equal "needs_decision", original.reload.status
    end
  end

  test "a completed visit without a recorded unloading end does not imply a prolonged stop" do
    company = companies(:one)
    zone = ActiveSupport::TimeZone[company.time_zone]
    day = company.local_date
    travel_to zone.local(day.year, day.month, day.day, 10, 35) do
      order = workflow_order(rows: [ { description: "Agua", unit: "box", quantity: 5 } ])
      run = workflow_plan([ order ])
      visit = order.reload.visit
      run.update_columns(status: "in_progress", declared_started_at: 1.hour.ago)
      visit.update_columns(status: "completed", arrived_at: 40.minutes.ago, completed_at: 1.minute.ago)

      IncidentAlerts.evaluate_company(company)
      assert_not company.incidents.exists?(source_key: "alert:long_stop:#{visit.id}:#{visit.arrived_at.to_i}")

      visit.update_columns(unloading_started_at: 35.minutes.ago, unloading_finished_at: 5.minutes.ago)
      IncidentAlerts.evaluate_company(company)
      assert company.incidents.exists?(source_key: "alert:long_stop:#{visit.id}:#{visit.arrived_at.to_i}")
    end
  end
end
