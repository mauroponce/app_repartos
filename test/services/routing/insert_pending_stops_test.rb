require "test_helper"

class Routing::InsertPendingStopsTest < ActiveSupport::TestCase
  test "conserva el orden manual y la próxima visita durante la ejecución" do
    date = Date.current
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Banfield")
    company = Company.create!(name: "Orden estable", province_name: "Buenos Aires")
    driver = company.users.create!(name: "Ana", email_address: "orden-#{SecureRandom.hex(4)}@test.local",
      role: "driver", password: "password123")
    route = company.delivery_routes.create!(scheduled_date: date, driver: driver, status: "in_progress",
      departure_time: "08:00", origin_type: "first_stop")
    existing = %w[Primera Segunda Tercera].each_with_index.map do |name, index|
      customer = company.customers.create!(name: name, street: "Calle #{index}", locality: locality,
        latitude: -34.7 + index * 0.01, longitude: -58.4, location_status: "confirmed")
      company.stops.create!(customer: customer, scheduled_date: date, delivery_route: route, position: index + 1)
    end
    addition_customer = company.customers.create!(name: "Nueva", street: "Calle nueva", locality: locality,
      latitude: -34.705, longitude: -58.4, location_status: "confirmed")
    addition = company.stops.create!(customer: addition_customer, scheduled_date: date)

    Routing::InsertPendingStops.new(route, [ addition ]).call

    ordered = route.stops.reload.ordered.to_a
    assert_equal existing.first.id, ordered.first.id
    assert_equal existing.map(&:id), ordered.reject { |stop| stop.id == addition.id }.map(&:id)
    assert route.reload.estimated_duration_minutes.positive?
  end
end
