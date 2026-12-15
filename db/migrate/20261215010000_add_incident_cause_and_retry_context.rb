class AddIncidentCauseAndRetryContext < ActiveRecord::Migration[8.1]
  def change
    create_table :incident_causes do |t|
      t.references :company, null: false, foreign_key: true
      t.string :group, null: false
      t.string :name, null: false, limit: 64
      t.string :normalized_name, null: false, limit: 128
      t.string :priority, null: false, default: "normal"
      t.boolean :comment_required, null: false, default: false
      t.boolean :active, null: false, default: true
      t.integer :position, null: false
      t.integer :lock_version, null: false, default: 0
      t.timestamps
    end
    add_index :incident_causes, [ :company_id, :id ], unique: true
    add_index :incident_causes, [ :company_id, :group, :normalized_name ], unique: true, name: "incident_cause_unique_name"
    add_index :incident_causes, [ :company_id, :group, :position ], unique: true, name: "incident_cause_order"
    add_check_constraint :incident_causes, "\"group\" IN ('visit', 'goods', 'route') AND priority IN ('normal', 'urgent') AND position > 0", name: "incident_cause_valid_configuration"

    add_reference :incidents, :incident_cause
    add_foreign_key :incidents, :incident_causes, column: [ :company_id, :incident_cause_id ], primary_key: [ :company_id, :id ], name: "incidents_tenant_cause"
    add_column :incidents, :cause_name, :string, limit: 64
    add_column :incidents, :outcome, :string
    add_column :incidents, :vehicle_blocked, :boolean, null: false, default: false
    add_reference :incidents, :retry_delivery_run
    add_foreign_key :incidents, :delivery_runs, column: [ :company_id, :retry_delivery_run_id ], primary_key: [ :company_id, :id ], name: "incidents_tenant_retry_run"
    add_reference :incidents, :parent_incident
    add_foreign_key :incidents, :incidents, column: [ :company_id, :parent_incident_id ], primary_key: [ :company_id, :id ], name: "incidents_tenant_parent"
    add_column :incidents, :location_latitude, :decimal, precision: 10, scale: 7
    add_column :incidents, :location_longitude, :decimal, precision: 10, scale: 7
    add_column :incidents, :location_accuracy, :decimal, precision: 10, scale: 2
    add_column :incidents, :location_captured_at, :datetime
    add_column :incidents, :location_source, :string
    add_check_constraint :incidents, "outcome IS NULL OR outcome IN ('failed', 'partial', 'pending_notice', 'route_problem', 'automatic')", name: "incidents_valid_outcome"
    add_check_constraint :incidents, "location_latitude IS NULL AND location_longitude IS NULL AND location_accuracy IS NULL AND location_captured_at IS NULL AND location_source IS NULL OR location_latitude BETWEEN -90 AND 90 AND location_longitude BETWEEN -180 AND 180 AND location_accuracy >= 0 AND location_captured_at IS NOT NULL AND location_source = 'driver_explicit'", name: "incidents_location_pair"
    add_index :incidents, [ :company_id, :retry_delivery_run_id ], unique: true, where: "retry_delivery_run_id IS NOT NULL", name: "incidents_one_retry_run"
  end
end
