class AddDriverOpportunityPermissionsToCompanies < ActiveRecord::Migration[8.1]
  def change
    add_column :companies, :driver_orders_enabled, :boolean, default: false, null: false
    add_column :companies, :driver_spontaneous_sales_enabled, :boolean, default: false, null: false
  end
end
