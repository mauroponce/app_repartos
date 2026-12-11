class PrepareRecurringCompaniesJob < ApplicationJob
  queue_as :default

  def perform
    Company.where(id: DeliverySchedule.active.select(:company_id)).find_each do |company|
      PrepareRecurringWorkJob.perform_later(company.id)
    end
  end
end
