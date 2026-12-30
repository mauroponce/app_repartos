class AddDriverOperationModeToCompanies < ActiveRecord::Migration[8.1]
  def change
    add_column :companies, :driver_operation_mode, :string, default: "operation", null: false
    add_check_constraint :companies, "driver_operation_mode IN ('sale_only', 'operation')",
      name: "companies_driver_operation_mode_valid"
  end
end
