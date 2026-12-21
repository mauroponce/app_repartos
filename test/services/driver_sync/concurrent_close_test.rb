require "test_helper"

class DriverSync::ConcurrentCloseTest < ActiveSupport::TestCase
  self.use_transactional_tests = false

  module AssignmentLockGate
    def lock!(*)
      if (gate = Thread.current[:rutahoy_assignment_gate])
        gate[:entered] << true
        gate[:release].pop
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
            payload: { stop_id: @stop.id, status: "delivered", collected_amount: 1000 + index }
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
      payload: { stop_id: @stop.id, status: "delivered", collected_amount: 1000 }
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
end
