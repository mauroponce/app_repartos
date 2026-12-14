require "test_helper"

class CustomerWeeklySettingsTest < ActiveSupport::TestCase
  setup do
    @company = companies(:one)
    @customer = @company.customers.create!(name: "Comercio tres días", address: "Mitre 456", city: "Adrogué")
    @rules = {
      "3" => { "selected" => "1", "mode" => "morning" },
      "4" => { "selected" => "1", "mode" => "preferred", "at" => "10:30" },
      "5" => { "selected" => "1", "mode" => "window", "from" => "18:00", "to" => "20:00" }
    }
  end

  test "independent weekday preferences persist and flexible mornings have no mandatory window" do
    settings = CustomerWeeklySettings.new(company: @company, customer: @customer, data: { kind: "visit", days: @rules })
    settings.apply!
    schedules = @customer.delivery_schedules.active.order(:weekday).to_a
    assert_equal [ 3, 4, 5 ], schedules.map(&:weekday)
    assert_equal %w[morning preferred window], schedules.map(&:time_preference)
    assert_nil schedules.first.window_start
    assert_nil schedules.first.preferred_time
    assert_equal "10:30", schedules.second.preferred_time.strftime("%H:%M")
    assert_equal [ "18:00", "20:00" ], [ schedules.last.window_start, schedules.last.window_end ].map { |time| time.strftime("%H:%M") }
    date = @company.local_date
    date += 1.day until date.cwday == 3
    order = DeliveryOrderGenerator.call(company: @company, date: date).find { |row| row.customer_id == @customer.id }
    assert_equal "morning", order.time_preference
    assert_nil order.window_start
  end

  test "editing selected days preserves schedule identity and does not change generated orders" do
    settings = CustomerWeeklySettings.new(company: @company, customer: @customer, data: { kind: "visit", days: @rules })
    settings.apply!
    thursday = @customer.delivery_schedules.find_by!(weekday: 4)
    date = @company.local_date
    date += 1.day until date.cwday == 4
    generated = DeliveryOrderGenerator.call(company: @company, date: date).find { |row| row.customer_id == @customer.id }
    settings = CustomerWeeklySettings.new(company: @company, customer: @customer,
      data: { kind: "visit", days: { "4" => { "selected" => "1", "mode" => "afternoon" } } })
    settings.apply!
    assert_equal thursday.id, @customer.delivery_schedules.active.sole.id
    assert_equal "afternoon", thursday.reload.time_preference
    assert_nil thursday.preferred_time
    assert_equal "preferred", generated.reload.time_preference
    assert_equal "10:30", generated.preferred_time.strftime("%H:%M")
  end

  test "invalid window and missing day reject the change" do
    assert_raises(ArgumentError) do
      CustomerWeeklySettings.new(company: @company, customer: @customer,
        data: { kind: "visit", days: { "5" => { "selected" => "1", "mode" => "window", "from" => "20:00", "to" => "18:00" } } }).apply!
    end
    assert_raises(ArgumentError) do
      CustomerWeeklySettings.new(company: @company, customer: @customer, data: { kind: "visit", days: {} }).apply!
    end
    assert_empty @customer.delivery_schedules
  end
end
