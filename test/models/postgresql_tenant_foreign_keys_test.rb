require "test_helper"

class PostgresqlTenantForeignKeysTest < ActiveSupport::TestCase
  test "database rejects a primary administrator from another company" do
    assert_cross_tenant_reference_rejected do
      companies(:one).update_columns(primary_administrator_id: users(:two).id)
    end
  end

  test "database rejects cross-company references in driver change history" do
    run = companies(:one).delivery_runs.create!(name: "Sur", scheduled_date: Date.current)
    other_run = companies(:two).delivery_runs.create!(name: "Norte", scheduled_date: Date.current)
    change = DeliveryRunDriverChange.create!(company: companies(:one), delivery_run: run,
      user: users(:one), from_driver: users(:driver), to_driver: users(:driver),
      assignment_version: 1, reason: "Prueba")

    { delivery_run_id: other_run.id, user_id: users(:two).id,
      from_driver_id: users(:other_driver).id, to_driver_id: users(:other_driver).id }.each do |column, id|
      assert_cross_tenant_reference_rejected { change.update_columns(column => id) }
    end
  end

  test "database rejects cross-company runs in offline receipts and manual calculations" do
    run = companies(:one).delivery_runs.create!(name: "Sur", scheduled_date: Date.current)
    other_run = companies(:two).delivery_runs.create!(name: "Norte", scheduled_date: Date.current)
    receipt = DriverSyncOperation.create!(company: companies(:one), user: users(:driver),
      delivery_run: run, operation_id: SecureRandom.uuid, payload: {}, payload_digest: "test", status: "invalid")
    calculation = ManualRouteCalculation.create!(company: companies(:one), delivery_run: run,
      fingerprint: "test", state: "queued")

    assert_cross_tenant_reference_rejected { receipt.update_columns(delivery_run_id: other_run.id) }
    assert_cross_tenant_reference_rejected { calculation.update_columns(delivery_run_id: other_run.id) }
  end

  private

  def assert_cross_tenant_reference_rejected(&block)
    assert_raises(ActiveRecord::InvalidForeignKey) do
      ApplicationRecord.transaction(requires_new: true, &block)
    end
  end
end
