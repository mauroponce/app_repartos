class AddV2CompanyPlanningRules < ActiveRecord::Migration[8.1]
  def change
    add_column :companies, :vehicles_enabled, :boolean, null: false, default: false
    add_column :companies, :capacity_control_enabled, :boolean, null: false, default: true
    add_column :companies, :work_schedule_enabled, :boolean, null: false, default: true
    add_column :companies, :reload_minutes, :integer, null: false, default: 15
    add_column :companies, :country_code, :string, limit: 2, null: false, default: "ar"
    change_column_default :companies, :routing_service_minutes, from: 5, to: 10
    add_check_constraint :companies, "reload_minutes >= 0 AND reload_minutes <= 180", name: "companies_reload_minutes_valid"
    add_check_constraint :companies, "country_code = '' OR country_code ~ '^[a-z]{2}$'", name: "companies_country_code_valid"
  end
end
