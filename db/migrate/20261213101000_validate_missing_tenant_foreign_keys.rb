class ValidateMissingTenantForeignKeys < ActiveRecord::Migration[8.1]
  def up
    validate_foreign_key :companies, name: "companies_primary_admin_tenant"
    %w[run actor from_driver to_driver].each do |role|
      validate_foreign_key :delivery_run_driver_changes, name: "driver_changes_#{role}_tenant"
    end
    validate_foreign_key :driver_sync_operations, name: "driver_sync_run_tenant"
    validate_foreign_key :manual_route_calculations, name: "manual_calculation_run_tenant"
  end

  def down
    # Validation does not change the accepted data; the preceding migration owns the keys.
  end
end
