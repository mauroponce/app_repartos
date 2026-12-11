class AddRoutingWorkdayMinutesToCompanies < ActiveRecord::Migration[8.0]
  def change
    add_column :companies, :routing_workday_minutes, :integer
    add_check_constraint :companies, "routing_workday_minutes IS NULL OR routing_workday_minutes BETWEEN 60 AND 1440", name: "company_routing_workday_minutes"
  end
end
