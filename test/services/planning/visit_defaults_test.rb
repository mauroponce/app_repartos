require "test_helper"

class Planning::VisitDefaultsTest < ActiveSupport::TestCase
  setup do
    @date = Date.current.next_occurring(:monday)
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Banfield")
    @company = Company.create!(name: "Agua visitas", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 2000, water_price_12l: 1500)
    @usual = @company.users.create!(name: "Habitual", email_address: "habitual-#{SecureRandom.hex(4)}@test.local", role: "driver", password: "password123")
    @replacement = @company.users.create!(name: "Reemplazo", email_address: "reemplazo-#{SecureRandom.hex(4)}@test.local", role: "driver", password: "password123")
    @customer = @company.customers.create!(name: "Cliente", street: "Belgrano", street_number: "100", locality: locality, usual_driver: @usual)
  end

  test "sugiere el recorrido seleccionado antes que el habitual sin crear rutas" do
    route = @company.delivery_routes.create!(scheduled_date: @date, driver: @replacement, status: "draft", departure_time: "08:00", origin_type: "first_stop")
    defaults = defaults(preferred_target: "route:#{route.id}")

    assert_equal "route:#{route.id}", defaults.suggested_target
    assert_equal 1, @company.delivery_routes.count
  end

  test "usa la recurrencia vigente y su horario" do
    @customer.customer_schedules.create!(company: @company, weekday: @date.cwday, starts_on: @date, interval_weeks: 1,
      usual_driver: @replacement, time_window_mode: "morning")

    assert_equal "driver:#{@replacement.id}", defaults.suggested_target
    assert_equal "morning", defaults.time_mode
    assert_equal "Mañana", defaults.time_label
  end

  test "usa reemplazo ante ausencia y deja sin asignar si no hay cobertura" do
    absence = @company.driver_absences.create!(driver: @usual, starts_on: @date, ends_on: @date, reason: "sick", replacement_driver: @replacement)
    assert_equal "driver:#{@replacement.id}", defaults.suggested_target

    absence.update!(replacement_driver: nil)
    assert_nil defaults.suggested_target
  end

  test "descarta una elección inválida por ausencia" do
    @company.driver_absences.create!(driver: @replacement, starts_on: @date, ends_on: @date, reason: "day_off")

    assert_equal "driver:#{@usual.id}", defaults(preferred_target: "driver:#{@replacement.id}").suggested_target
  end

  private

  def defaults(preferred_target: nil)
    Planning::VisitDefaults.new(company: @company, customer: @customer, date: @date, preferred_target: preferred_target)
  end
end
