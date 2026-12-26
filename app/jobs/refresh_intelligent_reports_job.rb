class RefreshIntelligentReportsJob < ApplicationJob
  queue_as :default

  def perform(company_id, date)
    company = Company.find_by(id: company_id)
    return unless company

    company.intelligent_reports.where("period_start <= ? AND period_end >= ?", date, date).find_each(&:refresh!)
  end
end
