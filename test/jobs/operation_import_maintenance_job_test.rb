require "test_helper"

class OperationImportMaintenanceJobTest < ActiveJob::TestCase
  test "stalled stages and geocodes are requeued without changing records" do
    company = companies(:one)
    batch = company.operation_imports.create!(sha256: SecureRandom.hex(32), state: "analyzing")
    batch.update_columns(updated_at: 10.minutes.ago)
    customer = company.customers.create!(name: "Pendiente", address: "Uno 123", city: "Burzaco", location_verification: "pending")
    customer.update_columns(geocoding_requested_at: 10.minutes.ago)
    assert_enqueued_with(job: OperationImportJob, args: [ company.id, batch.id, "analyze" ]) do
      assert_enqueued_with(job: GeocodeCustomerJob, args: [ company.id, customer.id ]) do
        OperationImportMaintenanceJob.perform_now
      end
    end
    assert_equal "analyzing", batch.reload.state
    assert_not customer.reload.located?
  end
end
