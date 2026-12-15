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

  test "editing a recurrent day preserves existing merchandise in both groups" do
    monday = @company.local_date + ((8 - @company.local_date.cwday) % 7).days
    first = @company.delivery_schedules.create!(customer: @customer, weekday: 1, starts_on: monday,
      group_key: SecureRandom.uuid, operation_kind: "pedido_semanal")
    product = first.delivery_schedule_items.create!(company: @company, description: "Agua", unit: "box", quantity: 3)
    second = @company.delivery_schedules.create!(customer: @customer, weekday: 2, starts_on: monday,
      group_key: SecureRandom.uuid, operation_kind: "pedido_semanal")
    second.delivery_schedule_items.create!(company: @company, description: "Gaseosa", unit: "box", quantity: 5)

    form = CustomerWeeklySettings.form_data(customer: @customer, date: monday, group_key: second.group_key)
    assert_equal second.group_key, form["group_key"]
    assert_equal [ "2" ], form["days"].keys
    CustomerWeeklySettings.new(company: @company, customer: @customer,
      data: { group_key: second.group_key, kind: "visit", days: { "2" => { selected: "1", mode: "afternoon" } } }).apply!

    assert first.reload.active?
    assert_equal product.id, first.delivery_schedule_items.sole.id
    assert_equal 3, first.delivery_schedule_items.sole.quantity
    assert_equal "afternoon", second.reload.time_preference
    assert_equal 5, second.delivery_schedule_items.sole.quantity
  end

  test "new recurrent day inherits historical merchandise without exposing a fixed option" do
    monday = @company.local_date + ((8 - @company.local_date.cwday) % 7).days
    schedule = @company.delivery_schedules.create!(customer: @customer, weekday: 1, starts_on: monday,
      group_key: SecureRandom.uuid, operation_kind: "pedido_semanal", package_count: 8)
    schedule.delivery_schedule_items.create!(company: @company, description: "Pan", unit: "box", quantity: 8)
    form = CustomerWeeklySettings.form_data(customer: @customer, date: monday)
    assert_equal "visit", form["kind"]
    assert_not_includes CustomerWeeklySettings::KINDS.keys, "fixed"
    form["days"]["3"] = { "selected" => "1", "mode" => "morning" }
    CustomerWeeklySettings.new(company: @company, customer: @customer, data: form).apply!
    added = @customer.delivery_schedules.active.find_by!(weekday: 3)
    assert_equal "pedido_semanal", added.operation_kind
    assert_equal 8, added.package_count
    assert_equal [ "Pan", 8 ], [ added.delivery_schedule_items.sole.description, added.delivery_schedule_items.sole.quantity.to_i ]
    assert_equal [ "Pan", 8 ], [ schedule.reload.delivery_schedule_items.sole.description, schedule.delivery_schedule_items.sole.quantity.to_i ]
    assert_raises(ArgumentError) do
      CustomerWeeklySettings.new(company: @company, customer: @customer, data: form.merge("kind" => "fixed")).apply!
    end
  end

  test "changing only one weekday time preserves different merchandise in the same group" do
    key = SecureRandom.uuid
    monday = @company.local_date + ((8 - @company.local_date.cwday) % 7).days
    first = @company.delivery_schedules.create!(customer: @customer, weekday: 1, starts_on: monday,
      group_key: key, operation_kind: "pedido_semanal")
    first_item = first.delivery_schedule_items.create!(company: @company, description: "Agua", unit: "box", quantity: 3)
    second = @company.delivery_schedules.create!(customer: @customer, weekday: 2, starts_on: monday,
      group_key: key, operation_kind: "pedido_semanal")
    second_item = second.delivery_schedule_items.create!(company: @company, description: "Leche", unit: "box", quantity: 2)
    form = CustomerWeeklySettings.form_data(customer: @customer, date: monday, group_key: key)
    form["days"]["2"]["mode"] = "preferred"
    form["days"]["2"]["at"] = "10:30"
    CustomerWeeklySettings.new(company: @company, customer: @customer, data: form).apply!
    assert_equal [ first_item.id, "Agua", 3 ], [ first.delivery_schedule_items.reload.sole.id,
      first.delivery_schedule_items.sole.description, first.delivery_schedule_items.sole.quantity.to_i ]
    assert_equal [ second_item.id, "Leche", 2 ], [ second.delivery_schedule_items.reload.sole.id,
      second.delivery_schedule_items.sole.description, second.delivery_schedule_items.sole.quantity.to_i ]
    assert_equal "10:30", second.reload.preferred_time.strftime("%H:%M")
  end
end
