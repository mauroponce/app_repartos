class IncidentAlertsJob < ApplicationJob
  queue_as :default

  def perform
    Company.find_each { |company| IncidentAlerts.evaluate_company(company) }
  end
end
