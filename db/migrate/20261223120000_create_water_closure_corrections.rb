class CreateWaterClosureCorrections < ActiveRecord::Migration[8.1]
  def change
    create_table :water_closure_corrections do |t|
      t.references :company, null: false, foreign_key: true
      t.references :stop, null: false, foreign_key: true
      t.references :actor, null: false, foreign_key: { to_table: :users }
      t.references :sync_operation, null: false, foreign_key: true
      t.uuid :correction_id, null: false
      t.text :reason, null: false
      t.jsonb :request_data, null: false
      t.jsonb :before_state, null: false
      t.jsonb :after_state, null: false
      t.decimal :sale_difference, precision: 14, scale: 2, null: false
      t.timestamps
      t.index [ :company_id, :correction_id ], unique: true
    end
    add_reference :water_container_movements, :water_closure_correction, foreign_key: true, index: { name: 'index_water_movements_on_closure_correction' }
    add_reference :water_account_entries, :water_closure_correction, foreign_key: true, index: { name: 'index_water_entries_on_closure_correction' }
    add_index :water_account_entries, :water_closure_correction_id, unique: true, where: "water_closure_correction_id IS NOT NULL", name: "index_water_entries_unique_closure_correction"
    add_index :water_container_movements, [ :water_closure_correction_id, :returnable_container_type_id ], unique: true,
      where: "water_closure_correction_id IS NOT NULL", name: "index_water_movements_unique_correction_type"
  end
end
