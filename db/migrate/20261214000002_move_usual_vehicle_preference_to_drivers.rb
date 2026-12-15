class MoveUsualVehiclePreferenceToDrivers < ActiveRecord::Migration[8.1]
  def up
    conflicting_drivers = select_values(<<~SQL)
      SELECT usual_driver_id
      FROM vehicles
      WHERE usual_driver_id IS NOT NULL
      GROUP BY company_id, usual_driver_id
      HAVING count(*) > 1
    SQL
    if conflicting_drivers.any?
      raise ActiveRecord::IrreversibleMigration,
        "Conductores con más de un vehículo habitual: #{conflicting_drivers.join(', ')}. Reconciliá esos datos antes de migrar."
    end

    add_reference :users, :usual_vehicle, index: false
    execute <<~SQL
      UPDATE users
      SET usual_vehicle_id = vehicles.id
      FROM vehicles
      WHERE users.company_id = vehicles.company_id
        AND users.id = vehicles.usual_driver_id
    SQL
    add_index :users, [ :company_id, :usual_vehicle_id ], name: "users_company_usual_vehicle"
    add_foreign_key :users, :vehicles, column: [ :company_id, :usual_vehicle_id ],
      primary_key: [ :company_id, :id ], name: "users_tenant_usual_vehicle"
    remove_foreign_key :vehicles, :users, column: [ :company_id, :usual_driver_id ]
    remove_column :vehicles, :usual_driver_id, :bigint
  end

  def down
    raise ActiveRecord::IrreversibleMigration, "La preferencia de vehículo debe conservarse en users"
  end
end
