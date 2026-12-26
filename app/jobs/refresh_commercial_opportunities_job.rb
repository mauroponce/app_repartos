class RefreshCommercialOpportunitiesJob < ApplicationJob
  queue_as :default

  def perform(company_id = nil)
    companies = Company.active.where(business_type: "water_delivery", commercial_suggestions_enabled: true)
    companies = companies.where(id: company_id) if company_id
    companies.find_each do |company|
      CommercialOpportunities::Refresh.new(company: company).call
    rescue StandardError => error
      Rails.error.report(error, handled: true, context: { company_id: company.id })
    end
  end
end
