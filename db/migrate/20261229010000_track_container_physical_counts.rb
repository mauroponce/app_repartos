class TrackContainerPhysicalCounts < ActiveRecord::Migration[8.1]
  def change
    add_column :customer_container_balances, :last_physical_count_movement_id, :bigint
    add_column :water_container_movements, :physical_count_reference_id, :bigint
    add_column :water_container_movements, :applied_to_balance, :boolean, default: true, null: false
    add_index :water_container_movements, [ :company_id, :applied_to_balance ], name: "index_water_movements_reconciliation"
    reversible do |direction|
      direction.up do
        execute <<~SQL
          UPDATE customer_container_balances balance
          SET last_physical_count_movement_id = (
            SELECT MAX(movement.id) FROM water_container_movements movement
            WHERE movement.company_id = balance.company_id AND movement.customer_id = balance.customer_id
              AND movement.returnable_container_type_id = balance.returnable_container_type_id
              AND movement.kind IN ('initial', 'balance_correction')
              AND movement.reason NOT LIKE 'Cantidad inicial de importación%'
          )
        SQL
        execute <<~SQL
          UPDATE water_container_movements count
          SET physical_count_reference_id = COALESCE((
            SELECT MAX(previous.id) FROM water_container_movements previous
            WHERE previous.company_id = count.company_id AND previous.customer_id = count.customer_id
              AND previous.returnable_container_type_id = count.returnable_container_type_id
              AND previous.id < count.id
          ), 0)
          WHERE count.kind IN ('initial', 'balance_correction')
            AND count.reason NOT LIKE 'Cantidad inicial de importación%'
        SQL
      end
    end
  end
end
