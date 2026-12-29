require "test_helper"

class DriverSync::ConcurrentCloseTest < ActiveSupport::TestCase
  self.use_transactional_tests = false

  module AssignmentLockGate
    def lock!(*)
      if (gate = Thread.current[:rutahoy_assignment_gate])
        gate[:entered] << true
        gate[:release].pop
        Thread.current[:rutahoy_assignment_gate] = nil
      end
      super
    end
  end
  Stop.prepend(AssignmentLockGate) unless Stop.ancestors.include?(AssignmentLockGate)

  setup do
    @locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Concurrente")
    @company = Company.create!(name: "Concurrente", province_name: "Buenos Aires")
    @driver = @company.users.create!(name: "Chofer", email_address: "concurrent-#{SecureRandom.hex(5)}@test.com",
      password: "Password123!", role: "driver")
    customer = @company.customers.create!(name: "Local", street: "Maipú", locality: @locality)
    route = @company.delivery_routes.create!(scheduled_date: Date.current, driver: @driver, status: "published")
    @stop = @company.stops.create!(scheduled_date: Date.current, customer: customer, delivery_route: route,
      amount_to_collect: 2000)
  end

  teardown do
    if @company
      @company.water_container_movements.delete_all
      @company.sync_operations.delete_all
      @company.stops.destroy_all
      @company.delivery_routes.destroy_all
      @company.customers.destroy_all
      @company.users.destroy_all
      @company.incident_causes.destroy_all
      @company.destroy!
    end
    @locality&.destroy!
  end

  test "two concurrent close requests apply only one closure" do
    gate = Queue.new
    results = Queue.new
    threads = 2.times.map do |index|
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          gate.pop
          result = DriverSync::ProcessOperation.new(user: User.find(@driver.id), params: {
            operation_id: SecureRandom.uuid, action: "close_stop",
            payload: { stop_id: @stop.id, status: "delivered", collected_amount: 1000 + index, payment_method: "cash" }
          }).call
          results << result.operation.status
        end
      end
    end
    2.times { gate << true }
    threads.each(&:join)
    assert_equal %w[applied conflict], 2.times.map { results.pop }.sort
    assert_includes [ 1000, 1001 ], @stop.reload.collected_amount.to_i
    assert_equal 1, @company.sync_operations.where(status: "applied", action: "close_stop").count
  end

  test "two routes visiting one water customer close without container movements" do
    @company.update!(water_enabled: true, water_price_20l: 4500, water_price_12l: 3000)
    @stop.update!(water_planned_20l: 1, water_unit_price_20l: 4500, amount_to_collect: 4500)
    other_driver = @company.users.create!(name: "Otro", email_address: "water-concurrent-#{SecureRandom.hex(5)}@test.com",
      password: "Password123!", role: "driver")
    other_route = @company.delivery_routes.create!(scheduled_date: Date.current, driver: other_driver, status: "published")
    other_stop = @company.stops.create!(scheduled_date: Date.current, customer: @stop.customer,
      delivery_route: other_route, water_planned_20l: 1, water_unit_price_20l: 4500, amount_to_collect: 4500)
    gate = Queue.new
    results = Queue.new
    [ [ @driver.id, @stop.id ], [ other_driver.id, other_stop.id ] ].map do |driver_id, stop_id|
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          gate.pop
          result = DriverSync::ProcessOperation.new(user: User.find(driver_id), params: {
            operation_id: SecureRandom.uuid, action: "close_stop",
            payload: { stop_id:, status: "delivered", water_delivered_20l: 1 }
          }).call
          results << result.operation.status
        end
      end
    end.tap do |threads|
      2.times { gate << true }
      threads.each(&:join)
    end
    assert_equal %w[applied applied], 2.times.map { results.pop }.sort
    assert_equal 0, @stop.customer.reload.water_balance_20l
    assert_empty @company.water_container_movements.where(kind: "closure")
  end

  test "two devices closing one water delivery visit create one container movement" do
    water_company = Company.create!(name: "Agua concurrente", province_name: "Buenos Aires",
      business_type: "water_delivery", water_price_20l: 4500, water_price_12l: 3000)
    driver = water_company.users.create!(name: "Chofer agua", email_address: "water-device-#{SecureRandom.hex(5)}@test.com",
      password: "Password123!", role: "driver")
    customer = water_company.customers.create!(name: "Local agua", street: "Maipú", locality: @locality)
    route = water_company.delivery_routes.create!(scheduled_date: Date.current, driver: driver, status: "published")
    stop = water_company.stops.create!(scheduled_date: Date.current, customer: customer, delivery_route: route,
      water_planned_20l: 1, water_unit_price_20l: 4500)
    gate = Queue.new
    results = Queue.new
    threads = 2.times.map do
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          gate.pop
          result = DriverSync::ProcessOperation.new(user: User.find(driver.id), params: {
            operation_id: SecureRandom.uuid, action: "close_stop",
            payload: { stop_id: stop.id, payload_version: 2, water_visit_version: stop.water_visit_version,
              status: "delivered", water_delivered_20l: 1, payments: {} }
          }).call
          results << result.operation.status
        end
      end
    end
    2.times { gate << true }
    threads.each(&:join)
    assert_equal %w[applied conflict], 2.times.map { results.pop }.sort
    assert_equal [ 1 ], water_company.water_container_movements.where(kind: "closure").pluck(:delta)
    balance = customer.customer_container_balances.find_by!(returnable_container_type: water_company.returnable_container_types.find_by!(historical_key: "water_20l"))
    assert_equal 1, balance.quantity
    assert_not balance.opening_known?
  ensure
    threads&.each(&:join)
    if water_company&.persisted?
      WaterAccountEntry.where(company_id: water_company.id).delete_all
      WaterPayment.where(company_id: water_company.id).delete_all
      WaterContainerMovement.where(company_id: water_company.id).delete_all
      SyncOperation.where(company_id: water_company.id).delete_all
      water_company.stops.destroy_all
      water_company.delivery_routes.destroy_all
      water_company.customers.destroy_all
      water_company.users.destroy_all
      water_company.incident_causes.destroy_all
      water_company.destroy!
    end
  end

  test "physical count concurrent with driver synchronization preserves the observed quantity" do
    water_company = Company.create!(name: "Conteo concurrente", province_name: "Buenos Aires",
      business_type: "water_delivery", water_price_20l: 1000, water_price_12l: 600)
    admin = water_company.users.create!(name: "Admin", email_address: "count-admin-#{SecureRandom.hex(5)}@test.com",
      password: "Password123!", role: "admin")
    driver = water_company.users.create!(name: "Chofer", email_address: "count-driver-#{SecureRandom.hex(5)}@test.com",
      password: "Password123!", role: "driver")
    customer = water_company.customers.create!(name: "Cliente", street: "Maipú", locality: @locality,
      water_account_opening_known: true)
    type = water_company.returnable_container_types.find_by!(historical_key: "water_20l")
    route = water_company.delivery_routes.create!(scheduled_date: Date.current, driver: driver, status: "published")
    stop = water_company.stops.create!(scheduled_date: Date.current, customer: customer, delivery_route: route,
      water_planned_20l: 2, water_unit_price_20l: 1000)
    gate = Queue.new
    results = Queue.new
    threads = [
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          gate.pop
          results << ContainerBalances::SetBalance.call(customer: Customer.find(customer.id), type: type,
            quantity: 5, actor: admin, reason: "Conteo físico concurrente").quantity
        end
      end,
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          gate.pop
          results << DriverSync::ProcessOperation.new(user: User.find(driver.id), params: {
            operation_id: SecureRandom.uuid, action: "close_stop", payload: {
              stop_id: stop.id, payload_version: 2, water_visit_version: stop.water_visit_version,
              status: "delivered", water_delivered_20l: 2, payments: {} }
          }).call.operation.status
        end
      end
    ]
    2.times { gate << true }
    threads.each(&:join)
    assert_equal [ 5, "applied" ], 2.times.map { results.pop }.sort_by(&:to_s)
    balance = customer.customer_container_balances.find_by!(returnable_container_type: type)
    assert_equal 5, balance.quantity
    assert_equal 1, stop.water_container_movements.count
    assert_equal 1, stop.water_account_entries.where(kind: "sale").count
    assert_empty ContainerBalances::Audit.new(company: water_company).call.select { |finding| finding.code == "balance_mismatch" }
  ensure
    threads&.each(&:join)
    if water_company&.persisted?
      WaterAccountEntry.where(company_id: water_company.id).delete_all
      WaterPayment.where(company_id: water_company.id).delete_all
      WaterContainerMovement.where(company_id: water_company.id).delete_all
      CustomerContainerBalance.where(company_id: water_company.id).delete_all
      SyncOperation.where(company_id: water_company.id).delete_all
      water_company.stops.destroy_all
      water_company.delivery_routes.destroy_all
      water_company.customers.destroy_all
      water_company.users.destroy_all
      water_company.incident_causes.destroy_all
      water_company.destroy!
    end
  end

  test "administrator reassignment loaded before a close cannot reopen the visit" do
    admin = @company.users.create!(name: "Admin", email_address: "admin-#{SecureRandom.hex(5)}@test.com",
      password: "Password123!", role: "admin")
    target = @company.delivery_routes.create!(scheduled_date: Date.current, driver: nil, status: "draft")
    session = ActionDispatch::Integration::Session.new(Rails.application)
    session.post Rails.application.routes.url_helpers.session_path,
      params: { email_address: admin.email_address, password: "Password123!" }
    gate = { entered: Queue.new, release: Queue.new }
    assignment = Thread.new do
      ActiveRecord::Base.connection_pool.with_connection do
        Thread.current[:rutahoy_assignment_gate] = gate
        session.patch Rails.application.routes.url_helpers.assign_admin_stop_path(@stop),
          params: { assign_target: "route:#{target.id}" }
      ensure
        Thread.current[:rutahoy_assignment_gate] = nil
      end
    end
    Timeout.timeout(10) { gate[:entered].pop }
    result = DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: SecureRandom.uuid, action: "close_stop",
      payload: { stop_id: @stop.id, status: "delivered", collected_amount: 1000, payment_method: "cash" }
    }).call
    assert_equal "applied", result.operation.status
    gate[:release] << true
    assignment.value
    assert_equal "delivered", @stop.reload.status
    assert_equal 1000, @stop.collected_amount.to_i
    assert_not_equal target.id, @stop.delivery_route_id
  ensure
    gate[:release] << true if gate && assignment&.alive?
    assignment&.join
  end

  test "administrative edit, omission, recovery and deletion cannot change a concurrent closure" do
    route = @stop.delivery_route
    helpers = Rails.application.routes.url_helpers
    actions = [
      [ :patch, :admin_stop_path, { stop: { notes: "Cambio tardío" } } ],
      [ :patch, :skip_admin_stop_path, {} ],
      [ :patch, :restore_admin_stop_path, {} ],
      [ :delete, :admin_stop_path, {} ]
    ]
    actions.each_with_index do |(method, route_name, params), index|
      stop = index.zero? ? @stop : @company.stops.create!(scheduled_date: Date.current,
        customer: @stop.customer, delivery_route: route, amount_to_collect: 2000)
      path = helpers.public_send(route_name, stop)
      route.reload.update!(status: "published", completed_at: nil)
      race_admin_action(method, path, params, stop)
      assert_equal "delivered", stop.reload.status
      assert_equal 1000, stop.collected_amount.to_i
      assert_equal route.id, stop.delivery_route_id
      assert_nil stop.notes
    end
  end

  test "route deletion and driver change cannot discard a concurrent closure" do
    route = @stop.delivery_route
    helpers = Rails.application.routes.url_helpers
    race_admin_action(:delete, helpers.admin_delivery_route_path(route), {}, @stop)
    assert_equal "delivered", @stop.reload.status
    assert route.reload.persisted?

    second = @company.stops.create!(scheduled_date: Date.current, customer: @stop.customer,
      delivery_route: route, amount_to_collect: 2000)
    route.reload.update!(status: "published", completed_at: nil)
    other_driver = @company.users.create!(name: "Otro", email_address: "other-#{SecureRandom.hex(5)}@test.com",
      password: "Password123!", role: "driver")
    race_admin_action(:patch, helpers.admin_delivery_route_path(route),
      { delivery_route: { driver_id: other_driver.id } }, second)
    assert_equal "delivered", second.reload.status
    assert_equal @driver.id, route.reload.driver_id
  end

  test "reordering cannot move a visit closed while the request waits" do
    @stop.update!(position: 1)
    neighbor = @company.stops.create!(scheduled_date: Date.current, customer: @stop.customer,
      delivery_route: @stop.delivery_route, position: 2)
    race_admin_action(:patch, Rails.application.routes.url_helpers.move_admin_stop_path(@stop),
      { direction: "down" }, @stop)
    assert_equal "delivered", @stop.reload.status
    assert_equal 1, @stop.position
    assert_equal 2, neighbor.reload.position
  end

  test "route consolidation rechecks a visit closed during its lock wait" do
    extra = @company.delivery_routes.create!(scheduled_date: Date.current, driver: @driver, status: "published")
    extra_stop = @company.stops.create!(scheduled_date: Date.current, customer: @stop.customer,
      delivery_route: extra, amount_to_collect: 2000)
    gate = { entered: Queue.new, release: Queue.new }
    consolidation = Thread.new do
      ActiveRecord::Base.connection_pool.with_connection do
        Thread.current[:rutahoy_assignment_gate] = gate
        Planning::ConsolidateDriverRoutes.new(company: @company, scheduled_date: Date.current).call
      ensure
        Thread.current[:rutahoy_assignment_gate] = nil
      end
    end
    Timeout.timeout(15) { gate[:entered].pop }
    result = DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: SecureRandom.uuid, action: "close_stop",
      payload: { stop_id: extra_stop.id, status: "delivered" }
    }).call
    assert_equal "applied", result.operation.status
    gate[:release] << true
    consolidation.value
    assert_equal extra.id, extra_stop.reload.delivery_route_id
    assert_equal "delivered", extra_stop.status
  ensure
    gate[:release] << true if gate && consolidation&.alive?
    consolidation&.join
  end

  test "planning refresh cannot cancel a route closed during inactive driver cleanup" do
    @driver.update!(active: false)
    route = @stop.delivery_route
    race_admin_action(:get, Rails.application.routes.url_helpers.admin_planning_path(date: Date.current), {}, @stop)
    assert_equal "delivered", @stop.reload.status
    assert_equal route.id, @stop.delivery_route_id
    assert_equal "completed", route.reload.status
    assert_equal @driver.id, route.driver_id
  end

  private

  def race_admin_action(method, path, params, stop)
    admin = @company.users.find_or_create_by!(email_address: "admin-#{@company.id}@test.com") do |user|
      user.name = "Admin"
      user.password = "Password123!"
      user.role = "admin"
    end
    session = ActionDispatch::Integration::Session.new(Rails.application)
    session.post Rails.application.routes.url_helpers.session_path,
      params: { email_address: admin.email_address, password: "Password123!" }
    gate = { entered: Queue.new, release: Queue.new }
    action = Thread.new do
      ActiveRecord::Base.connection_pool.with_connection do
        Thread.current[:rutahoy_assignment_gate] = gate
        session.public_send(method, path, params: params)
      ensure
        Thread.current[:rutahoy_assignment_gate] = nil
      end
    end
    Timeout.timeout(15) { gate[:entered].pop }
    result = DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: SecureRandom.uuid, action: "close_stop",
      payload: { stop_id: stop.id, status: "delivered", collected_amount: 1000, payment_method: "cash" }
    }).call
    assert_equal "applied", result.operation.status, "#{method} #{path}: #{result.operation.error_message}"
    gate[:release] << true
    action.value
  ensure
    gate[:release] << true if gate && action&.alive?
    action&.join
  end
end
