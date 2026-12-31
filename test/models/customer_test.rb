require "test_helper"

class CustomerTest < ActiveSupport::TestCase
  setup do
    @banfield = Locality.create!(
      province_code: "AR-B",
      province_name: "Buenos Aires",
      name: "Banfield",
      latitude: -34.7433,
      longitude: -58.3958
    )
    @cordoba = Locality.create!(
      province_code: "AR-X",
      province_name: "Córdoba",
      name: "Córdoba",
      latitude: -31.4201,
      longitude: -64.1888
    )
    @company = Company.create!(name: "Distribuidora Test", province_name: "Buenos Aires")
  end

  test "protects manually confirmed coordinates from automatic overwrite" do
    customer = @company.customers.create!(
      name: "Almacén Central",
      street: "Av. Alsina",
      street_number: "420",
      locality: @banfield,
      latitude: -34.7496,
      longitude: -58.3962,
      location_status: "confirmed",
      location_manually_confirmed: true
    )

    result = customer.apply_location!(latitude: -34.7000, longitude: -58.3000, status: "confirmed", manual: false)
    assert_equal false, result
    customer.reload
    assert_in_delta(-34.7496, customer.latitude.to_f, 0.0001)
    assert_in_delta(-58.3962, customer.longitude.to_f, 0.0001)
    assert customer.location_manually_confirmed?

    # Manual update IS allowed
    assert customer.apply_location!(latitude: -34.7501, longitude: -58.3970, status: "confirmed", manual: true)
    customer.reload
    assert_in_delta(-34.7501, customer.latitude.to_f, 0.0001)
  end

  test "la navegación usa domicilio escrito cuando el pin es aproximado" do
    customer = @company.customers.create!(name: "Casa", street: "Bynnon", street_number: "1800",
      locality: @banfield, latitude: -34.74, longitude: -58.39,
      location_status: "needs_review", location_precision: "street")
    stop = @company.stops.new(customer: customer, scheduled_date: Date.current)

    assert_nil stop.coordinates
    assert_includes stop.google_maps_url, "Bynnon"
    assert_not_includes stop.google_maps_url, "-34.74"
    assert_includes stop.waze_url, "Bynnon"
    customer.apply_location!(latitude: -34.75, longitude: -58.4, status: "confirmed", manual: true)
    assert_equal customer.coordinates, stop.coordinates
    assert_includes stop.google_maps_url, "-34.75"
    assert_equal "manual", customer.reload.location_precision
  end

  test "no permite declarar una precisión manual o exacta incoherente" do
    customer = @company.customers.new(name: "Casa", street: "Mitre", locality: @banfield,
      latitude: -34.74, longitude: -58.39, location_status: "confirmed", location_precision: "street")
    assert_not customer.valid?
    customer.location_status = "needs_review"
    customer.location_precision = "manual"
    assert_not customer.valid?
  end

  test "rejects locality outside company province" do
    customer = @company.customers.new(name: "Cliente Córdoba", street: "Colón", locality: @cordoba)
    assert_not customer.valid?
    assert_includes customer.errors[:locality].join, "Buenos Aires"
  end

  test "changing address invalidates old confirmed pin" do
    customer = @company.customers.create!(name: "Comercio", street: "Maipú", street_number: "10",
      locality: @banfield, latitude: -34.74, longitude: -58.39,
      location_status: "confirmed", location_manually_confirmed: true)
    customer.update!(street_number: "20")
    assert_nil customer.reload.coordinates
    assert_equal "unlocated", customer.location_status
    assert_not customer.location_manually_confirmed?
  end

  test "la confirmación explícita sólo protege el domicilio de esa actualización" do
    customer = @company.customers.create!(name: "Comercio", street: "Maipú", locality: @banfield,
      latitude: -34.74, longitude: -58.39, location_status: "confirmed", location_manually_confirmed: true)
    customer.location_confirmed_for_address = true
    customer.update!(street: "Mitre")
    assert customer.located?
    customer.update!(street: "Belgrano")
    assert_nil customer.reload.coordinates
    assert_equal "unlocated", customer.location_status
  end

  test "external code is unique within company but reusable in another company" do
    @company.customers.create!(name: "Local 1", street: "Maipú", locality: @banfield, external_code: "A-1")
    duplicate = @company.customers.new(name: "Local 2", street: "Mitre", locality: @banfield, external_code: "A-1")
    assert_not duplicate.valid?
    other = Company.create!(name: "Otra", province_name: "Buenos Aires")
    assert other.customers.create!(name: "Local 3", street: "Sarmiento", locality: @banfield, external_code: "A-1")
  end

  test "supports weekly and biweekly recurrence schedules" do
    customer = @company.customers.create!(name: "Panadería", street: "Maipú", street_number: "100", locality: @banfield)
    anchor_monday = Date.new(2026, 12, 14) # Monday

    biweekly = customer.customer_schedules.create!(
      company: @company,
      weekday: 1,
      interval_weeks: 2,
      starts_on: anchor_monday
    )

    assert biweekly.occurs_on?(Date.new(2026, 12, 14))
    assert_not biweekly.occurs_on?(Date.new(2026, 12, 21))
    assert biweekly.occurs_on?(Date.new(2026, 12, 28))
    assert_not biweekly.occurs_on?(Date.new(2026, 12, 15))
  end
end
