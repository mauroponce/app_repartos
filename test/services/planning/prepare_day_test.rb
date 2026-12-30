require "test_helper"

class Planning::PrepareDayTest < ActiveSupport::TestCase
  setup do
    @date = Time.current.in_time_zone("America/Argentina/Buenos_Aires").to_date
    @locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Lomas de Zamora")
    @company = Company.create!(name: "Jornada automática", province_name: "Buenos Aires")
    @driver = @company.users.create!(name: "Ana", email_address: "ana-#{SecureRandom.hex(4)}@test.local",
      role: "driver", password: "password123")
  end

  test "prepara la jornada recurrente sin administración y los reintentos no duplican" do
    customer = @company.customers.create!(name: "Cliente", street: "San Martín", locality: @locality,
      latitude: -34.7, longitude: -58.4, location_status: "confirmed", usual_driver: @driver)
    customer.customer_schedules.create!(company: @company, weekday: @date.cwday, starts_on: @date,
      interval_weeks: 1)

    2.times { Planning::PrepareDay.new(company: @company, scheduled_date: @date).call }

    assert_equal 1, @company.stops.for_date(@date).count
    assert_equal 1, @company.delivery_routes.for_date(@date).count
    route = @company.delivery_routes.for_date(@date).first
    assert_equal "published", route.status
    assert_equal @driver.id, route.driver_id
    assert_equal 1, route.delivery_route_events.where(kind: "published").count
  end

  test "no prepara una jornada histórica" do
    Planning::PrepareDay.new(company: @company, scheduled_date: @date - 1).call
    assert_empty @company.delivery_routes.for_date(@date - 1)
  end

  test "una empresa vacía no genera recorridos ni visitas" do
    Planning::PrepareDay.new(company: @company, scheduled_date: @date).call
    assert_empty @company.delivery_routes.for_date(@date)
    assert_empty @company.stops.for_date(@date)
  end

  test "deja sin asignar una visita de agua sin cobertura" do
    @company = Company.create!(name: "Agua automática", province_name: "Buenos Aires",
      business_type: "water_delivery", water_price_20l: 2000, water_price_12l: 1500)
    @driver = @company.users.create!(name: "Ana", email_address: "agua-#{SecureRandom.hex(4)}@test.local",
      role: "driver", password: "password123")
    customer = @company.customers.create!(name: "Cliente agua", street: "San Martín", locality: @locality,
      usual_driver: @driver)
    customer.customer_schedules.create!(company: @company, weekday: @date.cwday, starts_on: @date,
      interval_weeks: 1, usual_driver: @driver)
    @company.driver_absences.create!(driver: @driver, starts_on: @date, ends_on: @date, reason: "sick")

    Planning::PrepareDay.new(company: @company, scheduled_date: @date).call

    assert_nil @company.stops.for_date(@date).first.delivery_route_id
    assert_empty @company.delivery_routes.for_date(@date)
  end

  test "una recurrencia creada después de preparar la jornada entra al recorrido existente" do
    first = @company.customers.create!(name: "Primero", street: "Mitre", locality: @locality,
      latitude: -34.7, longitude: -58.4, location_status: "confirmed", usual_driver: @driver)
    first.customer_schedules.create!(company: @company, weekday: @date.cwday, starts_on: @date,
      interval_weeks: 1)
    Planning::PrepareDay.new(company: @company, scheduled_date: @date).call
    route = @company.delivery_routes.for_date(@date).find_by!(driver: @driver)

    second = @company.customers.create!(name: "Segundo", street: "Mitre", locality: @locality,
      latitude: -34.71, longitude: -58.4, location_status: "confirmed", usual_driver: @driver)
    second.customer_schedules.create!(company: @company, weekday: @date.cwday, starts_on: @date,
      interval_weeks: 1)
    Planning::SyncCustomerToday.new(customer: second).call

    assert_equal route.id, @company.stops.for_date(@date).find_by!(customer: second).delivery_route_id
    assert_equal "published", route.reload.status
    assert_equal 1, @company.delivery_routes.for_date(@date).count
  end

  test "una preferencia nueva actualiza la visita disponible sin alterar su asignación" do
    customer = @company.customers.create!(name: "Horario", street: "Mitre", locality: @locality,
      latitude: -34.7, longitude: -58.4, location_status: "confirmed", usual_driver: @driver)
    schedule = customer.customer_schedules.create!(company: @company, weekday: @date.cwday,
      starts_on: @date, interval_weeks: 1)
    Planning::PrepareDay.new(company: @company, scheduled_date: @date).call
    stop = @company.stops.for_date(@date).find_by!(customer: customer)
    route_id = stop.delivery_route_id

    schedule.update!(time_window_mode: "preferred", preferred_time: "10:00")
    Planning::SyncCustomerFutureStops.new(customer: customer, previous_usual_driver_id: @driver.id).call

    assert_equal route_id, stop.reload.delivery_route_id
    assert_equal "preferred", stop.time_window_mode
    assert_equal "10:00", stop.preferred_time.strftime("%H:%M")

    stop.update!(preferred_time: "11:00", time_window_locked: true)
    schedule.update!(preferred_time: "12:00")
    Planning::SyncCustomerFutureStops.new(customer: customer, previous_usual_driver_id: @driver.id).call
    assert_equal "11:00", stop.reload.preferred_time.strftime("%H:%M")
  end
end
