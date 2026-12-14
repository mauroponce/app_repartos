require "test_helper"

class WeeklyRouteManagementTest < ActiveSupport::TestCase
  setup do
    @company = companies(:one)
    @manager = users(:one)
    @camila = users(:driver)
    @date = @company.local_date
    @date += 1.day until @date.cwday == 1
    @schedule = @company.delivery_schedules.create!(customer: customers(:one), weekday: 1,
      starts_on: @date, operation_kind: "visita_semanal")
    @order = DeliveryOrderGenerator.call(company: @company, date: @date).find { |order| order.delivery_schedule_id == @schedule.id }
  end

  def save(run: nil, driver: @camila, repeat: true, scope: nil)
    PlanningPreparation.call(user: @manager, date: run&.scheduled_date || @date, run_id: run&.id,
      revision: run&.updated_at&.iso8601(6), generation_key: SecureRandom.uuid,
      order_ids: run ? run.delivery_orders.pluck(:id) : [ @order.id ], repeat_weekly: repeat, change_scope: scope,
      attributes: { name: "Vuelta habitual", driver_id: driver.id, vehicle_id: nil,
        planning_departure: "08:00", routing_origin: "open", routing_return_to_depot: false })
  end

  test "a saved Monday makes one independent draft next Monday without publishing it" do
    first = save
    assert first.weekly_route_template
    assert_equal [ @schedule.id ], first.weekly_route_template.weekly_route_members.pluck(:delivery_schedule_id)
    next_date = @date + 7.days
    assert_difference -> { @company.delivery_runs.count }, 1 do
      2.times { WeeklyRouteGenerator.call(company: @company, date: next_date) }
    end
    following = @company.delivery_runs.find_by!(generation_key: first.weekly_route_template.generation_key_for(next_date))
    assert following.draft?
    assert_nil following.route_publication
    assert_equal @camila.id, following.driver_id
    assert_equal [ @schedule.id ], following.delivery_orders.pluck(:delivery_schedule_id)
    assert_not_equal first.visits.first.id, following.visits.first.id
    assert_not_equal first.delivery_orders.first.id, following.delivery_orders.first.id
  end

  test "one date override and later version preserve the previous weeks" do
    first = save
    lucas = @company.users.create!(name: "Lucas", email_address: "lucas-#{SecureRandom.hex(5)}@example.test", password: "Password-test-2026", role: :driver)
    marcos = @company.users.create!(name: "Marcos", email_address: "marcos-#{SecureRandom.hex(5)}@example.test", password: "Password-test-2026", role: :driver)
    second_date = @date + 7.days
    WeeklyRouteGenerator.call(company: @company, date: second_date)
    second = @company.delivery_runs.find_by!(scheduled_date: second_date, weekly_route_auto: true)
    save(run: second, driver: lucas, scope: "once")
    assert_equal lucas.id, second.reload.driver_id
    third_date = @date + 14.days
    WeeklyRouteGenerator.call(company: @company, date: third_date)
    third = @company.delivery_runs.find_by!(scheduled_date: third_date, weekly_route_auto: true)
    assert_equal @camila.id, third.driver_id
    save(run: third, driver: marcos, scope: "future")
    fourth_date = @date + 21.days
    WeeklyRouteGenerator.call(company: @company, date: fourth_date)
    fourth = @company.delivery_runs.find_by!(scheduled_date: fourth_date, weekly_route_auto: true)
    assert_equal marcos.id, fourth.driver_id
    assert_equal @camila.id, first.reload.driver_id
    assert_equal lucas.id, second.reload.driver_id
    assert_equal 2, @company.weekly_route_templates.where(series_key: first.weekly_route_template.series_key).count
  end

  test "removing a date and stopping the rule free work without recreating published history" do
    first = save
    second_date = @date + 7.days
    WeeklyRouteGenerator.call(company: @company, date: second_date)
    second = @company.delivery_runs.find_by!(scheduled_date: second_date, weekly_route_auto: true)
    WeeklyRouteManagement.remove_draft!(company: @company, run: second)
    assert_nil @company.delivery_orders.find_by!(scheduled_date: second_date, delivery_schedule: @schedule).visit_id
    2.times { WeeklyRouteGenerator.call(company: @company, date: second_date) }
    assert second.reload.cancelled?
    WeeklyRouteManagement.stop!(company: @company, run: first, from: @date + 14.days)
    WeeklyRouteGenerator.call(company: @company, date: @date + 14.days)
    assert_nil @company.delivery_runs.find_by(scheduled_date: @date + 14.days, weekly_route_template_id: first.weekly_route_template_id)
    assert first.reload.draft?
  end
end
