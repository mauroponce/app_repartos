class AddWaterDeliveryFlow < ActiveRecord::Migration[8.1]
  def change
    add_column :companies, :water_enabled, :boolean, default: false, null: false
    add_column :companies, :water_price_20l, :decimal, precision: 12, scale: 2
    add_column :companies, :water_price_12l, :decimal, precision: 12, scale: 2

    %i[20l 12l].each do |size|
      add_column :customers, "water_usual_#{size}", :integer, default: 0, null: false
      add_column :customers, "water_balance_#{size}", :integer, default: 0, null: false
      add_column :customer_import_rows, "water_initial_#{size}", :integer
      add_column :stops, "water_planned_#{size}", :integer, default: 0, null: false
      add_column :stops, "water_delivered_#{size}", :integer, default: 0, null: false
      add_column :stops, "water_returned_#{size}", :integer, default: 0, null: false
      add_column :stops, "water_unit_price_#{size}", :decimal, precision: 12, scale: 2
    end

    create_table :water_container_movements do |t|
      t.references :company, null: false, foreign_key: true
      t.references :customer, null: false, foreign_key: true
      t.references :stop, foreign_key: true
      t.references :sync_operation, foreign_key: true
      t.references :actor, foreign_key: { to_table: :users }
      t.integer :size_liters, null: false
      t.string :kind, null: false
      t.integer :delta, null: false
      t.integer :balance_before, null: false
      t.integer :balance_after, null: false
      t.text :reason
      t.timestamps
    end
    add_index :water_container_movements, [ :company_id, :customer_id, :size_liters, :id ], name: "index_water_movements_on_customer_size"
    add_index :water_container_movements, [ :sync_operation_id, :size_liters ], unique: true, where: "sync_operation_id IS NOT NULL", name: "index_water_movements_on_operation_size"
    add_check_constraint :water_container_movements, "size_liters IN (12, 20) AND balance_after >= 0 AND balance_after = balance_before + delta", name: "water_movements_valid_balance"

    create_table :route_reconciliations do |t|
      t.references :company, null: false, foreign_key: true
      t.references :delivery_route, null: false, foreign_key: true, index: { unique: true }
      t.references :confirmed_by, null: false, foreign_key: { to_table: :users }
      t.decimal :expected_cash, precision: 12, scale: 2, null: false
      t.decimal :counted_cash, precision: 12, scale: 2, null: false
      t.decimal :difference, precision: 12, scale: 2, null: false
      t.decimal :collected_total, precision: 12, scale: 2, null: false
      t.text :reason
      t.datetime :confirmed_at, null: false
      t.timestamps
    end
  end
end
