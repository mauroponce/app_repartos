require "test_helper"

class DriverSettingsTest < ActiveSupport::TestCase
  test "work days, color and shared vehicle preference belong to the driver" do
    company = companies(:one)
    vehicle = company.vehicles.create!(name: "Unidad compartida", package_capacity: 80)
    first = DriverSettings.save!(company: company, driver: company.users.new(role: :driver),
      attributes: { name: "Camila", display_color: "#2362d4", usual_vehicle_id: vehicle.id },
      work_days: { "1" => { enabled: true, start: "08:00", end: "17:00" }, "2" => { enabled: true, start: "09:00", end: "18:00" } })
    second = DriverSettings.save!(company: company, driver: company.users.new(role: :driver),
      attributes: { name: "Lucas", usual_vehicle_id: vehicle.id }, work_days: {})
    assert_equal [ first.id, second.id ].sort, vehicle.usual_drivers.pluck(:id).sort
    assert_nil first.password_digest
    assert first.work_schedule_configured?
    assert second.work_schedule_configured?
    assert_equal [ [ 1, 480, 1020 ], [ 2, 540, 1080 ] ], first.driver_work_periods.order(:weekday).pluck(:weekday, :starts_at_minute, :ends_at_minute)

    DriverSettings.save!(company: company, driver: first, attributes: { name: "Camila" },
      work_days: { "1" => { enabled: true, start: "07:00", end: "16:00" }, "2" => { enabled: false } })
    assert_equal [ [ 1, 420, 960 ] ], first.driver_work_periods.reload.pluck(:weekday, :starts_at_minute, :ends_at_minute)
  end

  test "invalid times or cross-company vehicles do not partially save" do
    company = companies(:one)
    driver = users(:driver)
    original = driver.name
    assert_raises(ArgumentError) do
      DriverSettings.save!(company: company, driver: driver, attributes: { name: "Modificado" },
        work_days: { "1" => { enabled: true, start: "18:00", end: "08:00" } })
    end
    assert_equal original, driver.reload.name
    foreign = companies(:two).vehicles.create!(name: "Ajeno")
    assert_raises(ArgumentError) do
      DriverSettings.save!(company: company, driver: driver, attributes: { usual_vehicle_id: foreign.id })
    end
    assert_nil driver.reload.usual_vehicle_id
  end

  test "multiple drivers without access email keep independent records" do
    company = companies(:one)
    first = DriverSettings.save!(company: company, driver: company.users.new(role: :driver),
      attributes: { name: "Ana", email_address: "" })
    second = DriverSettings.save!(company: company, driver: company.users.new(role: :driver),
      attributes: { name: "Bruno", email_address: "   " })

    assert_nil first.reload.email_address
    assert_nil second.reload.email_address
    assert_not_equal first.id, second.id
    assert_nil first.password_digest
    assert_nil second.password_digest
  end
end
