require "test_helper"

class PrintSheetTimeTest < ActionDispatch::IntegrationTest
  test "printed route keeps each daily time preference label" do
    sign_in_as users(:one)
    company = companies(:one)
    date = company.local_date
    customer = customers(:one)
    choices = [
      { time_preference: "morning" }, { time_preference: "afternoon" },
      { time_preference: "preferred", preferred_time: "10:30" },
      { time_preference: "window", window_start: "18:00", window_end: "20:00" },
      { time_preference: "none" }
    ]
    orders = choices.map { |attributes| company.delivery_orders.create!(customer: customer, scheduled_date: date,
      operation_kind: "visit", load_units: 0, **attributes) }
    run = company.delivery_runs.new(name: "Vuelta de prueba", scheduled_date: date, status: :draft)
    DeliveryRunPlanner.call(company: company, delivery_run: run, order_ids: orders.map(&:id))

    get print_sheet_delivery_run_path(run)
    assert_response :success
    [ "Por la mañana", "Por la tarde", "Preferido · 10:30", "Ventana · 18:00–20:00", "Sin horario" ].each do |label|
      assert_select ".sheet-order", text: /#{Regexp.escape(label)}/
    end
  end
end
