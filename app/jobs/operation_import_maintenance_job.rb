class OperationImportMaintenanceJob < ApplicationJob
  queue_as :default

  def perform
    OperationImport.where(state: %w[reading analyzing importing]).where("updated_at < ?", 5.minutes.ago).find_each do |batch|
      stage = { "reading" => "read", "analyzing" => "analyze", "importing" => "commit" }.fetch(batch.state)
      OperationImportJob.perform_later(batch.company_id, batch.id, stage)
    end
    Customer.where("geocoding_requested_at < ? AND (geocoding_checked_at IS NULL OR geocoding_checked_at < geocoding_requested_at)", 5.minutes.ago).find_each do |customer|
      GeocodeCustomerJob.perform_later(customer.company_id, customer.id)
    end
  end
end
