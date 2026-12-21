require "test_helper"

class StopValidationsTest < ActiveSupport::TestCase
  test "collection requires payment method only for a positive amount" do
    stop = Stop.new(collected_amount: 100, payment_method: nil)
    stop.valid?
    assert_includes stop.errors[:payment_method], "es obligatorio cuando hay un importe cobrado"

    stop.assign_attributes(collected_amount: 0, payment_method: "cash")
    stop.valid?
    assert_includes stop.errors[:payment_method], "requiere un importe cobrado positivo"

    stop.assign_attributes(collected_amount: 50, payment_method: "cash")
    stop.valid?
    assert_empty stop.errors[:payment_method]
  end

  test "stop rejects customer from a different company" do
    company_a = Company.new(id: 1)
    company_b = Company.new(id: 2)
    customer_b = Customer.new(id: 10, company: company_b)

    stop = Stop.new(company: company_a, customer: customer_b, scheduled_date: Date.current)

    assert_not stop.valid?
    assert_includes stop.errors[:customer], "debe pertenecer a la misma empresa"
  end

  test "stop rejects delivery_route from a different company" do
    company_a = Company.new(id: 1)
    company_b = Company.new(id: 2)
    customer_a = Customer.new(id: 10, company: company_a)
    route_b = DeliveryRoute.new(id: 20, company: company_b)

    stop = Stop.new(
      company: company_a,
      customer: customer_a,
      delivery_route: route_b,
      scheduled_date: Date.current
    )

    assert_not stop.valid?
    assert_includes stop.errors[:delivery_route], "debe pertenecer a la misma empresa"
  end

  test "stop allows customer and delivery_route from the same company" do
    company = Company.new(id: 1)
    customer = Customer.new(id: 10, company: company)
    route = DeliveryRoute.new(id: 20, company: company, scheduled_date: Date.current)

    stop = Stop.new(
      company: company,
      customer: customer,
      delivery_route: route,
      scheduled_date: Date.current
    )

    stop.valid?
    assert_empty stop.errors[:customer]
    assert_empty stop.errors[:delivery_route]
  end

  test "company validates depot coordinate bounds" do
    company = Company.new(depot_latitude: -91, depot_longitude: 181)
    assert_not company.valid?
    assert_not_empty company.errors[:depot_latitude]
    assert_not_empty company.errors[:depot_longitude]

    valid_company = Company.new(depot_latitude: -34.6037, depot_longitude: -58.3816)
    valid_company.valid?
    assert_empty valid_company.errors[:depot_latitude]
    assert_empty valid_company.errors[:depot_longitude]
  end

  test "customer validates coordinate bounds" do
    customer = Customer.new(latitude: 95, longitude: -185)
    assert_not customer.valid?
    assert_not_empty customer.errors[:latitude]
    assert_not_empty customer.errors[:longitude]

    valid_customer = Customer.new(latitude: -34.6037, longitude: -58.3816)
    valid_customer.valid?
    assert_empty valid_customer.errors[:latitude]
    assert_empty valid_customer.errors[:longitude]
  end

  test "time_windowable validates window pair and order regardless of time_window_mode" do
    stop_partial = Stop.new(time_window_mode: "any", window_start: "09:00", window_end: nil)
    assert_not stop_partial.valid?
    assert_includes stop_partial.errors[:window_start], "y fin son obligatorios para una franja horaria"

    stop_inverted = Stop.new(time_window_mode: nil, window_start: "14:00", window_end: "12:00")
    assert_not stop_inverted.valid?
    assert_includes stop_inverted.errors[:window_end], "debe ser posterior al horario de inicio"

    stop_valid = Stop.new(time_window_mode: "any", window_start: "09:00", window_end: "12:00")
    stop_valid.valid?
    assert_empty stop_valid.errors[:window_start]
    assert_empty stop_valid.errors[:window_end]
  end

  test "customer_import_row validates coordinate pair, bounds, and normalizes blank coordinates to unlocated" do
    partial_row = CustomerImportRow.new(row_number: 1, latitude: -34.6, longitude: nil, location_status: "confirmed")
    assert_not partial_row.valid?
    assert_includes partial_row.errors[:latitude], "y longitud deben completarse juntas"

    oob_row = CustomerImportRow.new(row_number: 2, latitude: 91, longitude: -181, location_status: "confirmed")
    assert_not oob_row.valid?
    assert_not_empty oob_row.errors[:latitude]
    assert_not_empty oob_row.errors[:longitude]

    cleared_row = CustomerImportRow.new(row_number: 3, latitude: nil, longitude: nil, location_status: "confirmed")
    cleared_row.valid?
    assert_equal "unlocated", cleared_row.location_status
  end
end
