class CreateManualRouteCalculations < ActiveRecord::Migration[8.1]
  def change
    create_table :manual_route_calculations do |t|
      t.references :company, null: false, foreign_key: true
      t.references :delivery_run, null: false, foreign_key: true, index: { unique: true }
      t.string :state, null: false, default: "queued"
      t.string :fingerprint, null: false
      t.string :dataset_identity
      t.jsonb :result, null: false, default: {}
      t.text :error_message
      t.timestamps
    end
    add_check_constraint :manual_route_calculations, "state IN ('queued', 'processing', 'ready', 'failed')", name: "manual_route_calculation_state"
  end
end
