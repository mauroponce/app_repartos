class AddMissingTenantForeignKeys < ActiveRecord::Migration[8.1]
  def change
    add_foreign_key :companies, :users,
      column: [ :id, :primary_administrator_id ], primary_key: [ :company_id, :id ],
      name: "companies_primary_admin_tenant", validate: false

    add_foreign_key :delivery_run_driver_changes, :delivery_runs,
      column: [ :company_id, :delivery_run_id ], primary_key: [ :company_id, :id ],
      name: "driver_changes_run_tenant", validate: false

    { user_id: "actor", from_driver_id: "from_driver", to_driver_id: "to_driver" }.each do |column, role|
      add_foreign_key :delivery_run_driver_changes, :users,
        column: [ :company_id, column ], primary_key: [ :company_id, :id ],
        name: "driver_changes_#{role}_tenant", validate: false
    end

    add_foreign_key :driver_sync_operations, :delivery_runs,
      column: [ :company_id, :delivery_run_id ], primary_key: [ :company_id, :id ],
      name: "driver_sync_run_tenant", validate: false

    add_foreign_key :manual_route_calculations, :delivery_runs,
      column: [ :company_id, :delivery_run_id ], primary_key: [ :company_id, :id ],
      name: "manual_calculation_run_tenant", validate: false
  end
end
