class PrepareRecurringWorkJob < ApplicationJob
  queue_as :default

  def perform(company_id, from = nil, days = nil, request_token = nil)
    company = Company.find(company_id)
    start_date = from.present? ? Date.iso8601(from.to_s) : company.local_date
    horizon = (days || ENV.fetch("RECURRING_PREPARATION_DAYS", "7")).to_i.clamp(1, 31)
    horizon.times do |offset|
      DeliveryOrderGenerator.call(company: company, date: start_date + offset.days, return_orders: false)
    end
    if request_token
      RecurringPreparationRequest.where(company_id: company_id, scheduled_date: start_date, token: request_token)
        .update_all(completed_at: Time.current)
    end
  end
end
