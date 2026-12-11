require "test_helper"

class OperationsNewsTest < ActiveSupport::TestCase
  test "normalizes confirmed execution and administrative changes without repeating automatic incidents" do
    company = companies(:one)
    driver = users(:driver)
    manager = users(:one)
    date = company.local_date
    travel_to date.in_time_zone(company.time_zone).change(hour: 12) do
      orders = 3.times.map do |index|
        company.delivery_orders.create!(customer: customers(:one), scheduled_date: date, preferred_time: "#{9 + index}:00",
          delivery_order_items_attributes: [ { description: "Caja #{index}", unit: "box", quantity: 5 } ])
      end
      visit_order = company.delivery_orders.create!(customer: customers(:one), scheduled_date: date,
        operation_kind: "visit", load_units: 0, preferred_time: "14:00")
      run = company.delivery_runs.new(name: "Jornada real", scheduled_date: date, driver: driver, status: :assigned)
      DeliveryRunPlanner.call(company: company, delivery_run: run, order_ids: [ *orders.map(&:id), visit_order.id ])
      run.update!(declared_started_at: Time.current - 2.minutes, start_received_at: Time.current, status: :in_progress)
      [ [ orders[0], 5 ], [ orders[1], 2 ] ].each do |order, quantity|
        visit = order.reload.visit
        DriverVisitRecorder.call(user: driver, visit_id: visit.id, attributes: { status: "completed",
          items: [ { id: visit.delivery_items.first.id, delivered_quantity: quantity } ] })
      end
      DriverVisitRecorder.call(user: driver, visit_id: visit_order.reload.visit_id, attributes: { status: "completed", items: [] })
      company.incidents.create!(source_key: "manual:#{SecureRandom.uuid}", source: "manual", reporter: driver,
        driver: driver, delivery_run: run, kind: "vehicle", description: "Rueda de auxilio", occurred_at: Time.current)
      replacement = company.users.create!(name: "Chofer reemplazo", email_address: "news-#{SecureRandom.hex(4)}@test.local",
        role: :driver, password: "Password-2026")
      OperationsDriverAssignment.call(user: manager, run_id: run.id, driver_id: replacement.id,
        assignment_version: run.assignment_version, reason: "Relevo")
      vehicle = company.vehicles.create!(name: "Unidad news")
      OperationsVehicleAssignment.call(user: manager, run_id: run.id, vehicle_id: vehicle.id,
        vehicle_version: run.reload.vehicle_version, reason: "Relevo")
      OperationsDispatch.call(user: manager, order_id: orders[2].id, target_run_id: nil, date: date + 1,
        revision: OperationsDispatch.revision(orders[2].reload), reason: "Reprogramar")
      run.reload.update!(declared_finished_at: Time.current, finish_received_at: Time.current)
      company.driver_sync_operations.create!(user: replacement, visit_id: visit_order.visit_id, operation_id: SecureRandom.uuid,
        payload: {}, payload_digest: "0" * 64, status: "conflict")

      entries = OperationsNews.new(company: company, date: date).entries
      labels = entries.map(&:label)
      assert_includes labels, "Inicio declarado (dispositivo: 11:58)"
      assert_includes labels, "Fin de jornada declarado"
      assert_includes labels, "Entrega completa"
      assert_includes labels, "Entrega parcial"
      assert_includes labels, "Visita sin mercadería realizada"
      assert_includes labels, "Incidencia registrada: Problema con el vehículo"
      assert_includes labels, "Repartidor cambiado"
      assert_includes labels, "Vehículo cambiado"
      assert_includes labels, "Entrega reprogramada: Reprogramar"
      assert_equal 1, labels.count { |label| label.start_with?("Incidencia registrada") }
      assert_equal entries.map(&:key).uniq, entries.map(&:key)
      assert entries.each_cons(2).all? { |first, second| first.occurred_at >= second.occurred_at }
      assert entries.none? { |entry| entry.key.start_with?("sync:") }
    end
  end
end
