require "test_helper"

class Planning::WaterMaterializeConcurrencyTest < ActiveSupport::TestCase
  self.use_transactional_tests = false

  test "dos materializaciones simultáneas crean una sola visita y ruta" do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Banfield")
    company = Company.create!(name: "Concurrencia agua", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 2000, water_price_12l: 1500)
    driver = company.users.create!(name: "Repartidor", email_address: "plan-#{SecureRandom.hex(8)}@test.local", role: "driver", password: "password123")
    customer = company.customers.create!(name: "Cliente", street: "Mitre", locality: locality, usual_driver: driver)
    date = Date.current.next_occurring(:monday)
    customer.customer_schedules.create!(company: company, weekday: 1, starts_on: date, interval_weeks: 1, usual_driver: driver)
    ready, start = Queue.new, Queue.new
    threads = 2.times.map do
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          ready << true
          start.pop
          Planning::MaterializeDayStops.new(company: Company.find(company.id), scheduled_date: date).call
        end
      end
    end
    2.times { ready.pop }
    2.times { start << true }
    assert_equal 1, threads.sum(&:value)
    assert_equal 1, company.stops.for_date(date).count
    assert_equal 1, company.delivery_routes.for_date(date).count
  ensure
    threads&.each(&:join)
    company&.stops&.destroy_all
    company&.customer_schedules&.destroy_all
    company&.delivery_routes&.destroy_all
    company&.destroy!
    locality&.destroy!
  end
  test "la publicación concurrente permite incorporar la visita sin duplicar rutas" do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Banfield")
    company = Company.create!(name: "Publicación agua", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 2000, water_price_12l: 1500)
    driver = company.users.create!(name: "Repartidor", email_address: "publish-#{SecureRandom.hex(8)}@test.local", role: "driver", password: "password123")
    customer = company.customers.create!(name: "Cliente", street: "Mitre", locality: locality, usual_driver: driver)
    date = Date.current.next_occurring(:monday)
    customer.customer_schedules.create!(company: company, weekday: 1, starts_on: date, interval_weeks: 1, usual_driver: driver)
    route = company.delivery_routes.create!(scheduled_date: date, driver: driver, status: "draft", departure_time: "08:00", origin_type: "first_stop")
    ready, release = Queue.new, Queue.new
    publisher = Thread.new do
      ActiveRecord::Base.connection_pool.with_connection do
        Company.find(company.id).with_lock do
          DeliveryRoute.find(route.id).update!(status: "published")
          ready << true
          release.pop
        end
      end
    end
    ready.pop
    planner = Thread.new do
      ActiveRecord::Base.connection_pool.with_connection do
        Planning::MaterializeDayStops.new(company: Company.find(company.id), scheduled_date: date).call
      end
    end
    release << true
    publisher.value
    assert_equal 1, planner.value
    assert_equal route.id, company.stops.for_date(date).first!.delivery_route_id
    assert_equal "published", route.reload.status
    assert_equal 1, company.delivery_routes.for_date(date).count
  ensure
    release << true if publisher&.alive?
    publisher&.join
    planner&.join
    company&.stops&.destroy_all
    company&.customer_schedules&.destroy_all
    company&.delivery_routes&.destroy_all
    company&.destroy!
    locality&.destroy!
  end
end
