class AddDynamicReturnableContainers < ActiveRecord::Migration[8.1]
  def up
    add_column :products, :containers_per_unit, :integer, null: false, default: 1
    add_check_constraint :products, "containers_per_unit > 0", name: "products_positive_container_factor"

    create_table :customer_container_balances do |t|
      t.references :company, null: false, foreign_key: true
      t.bigint :customer_id, null: false
      t.bigint :returnable_container_type_id, null: false
      t.integer :quantity, null: false, default: 0
      t.boolean :opening_known, null: false, default: false
      t.timestamps
    end
    add_index :customer_container_balances, [ :company_id, :customer_id, :returnable_container_type_id ], unique: true, name: "index_customer_container_balances_unique"
    add_index :customer_container_balances, [ :company_id, :returnable_container_type_id ], name: "index_customer_container_balances_type"
    add_foreign_key :customer_container_balances, :customers, column: [ :company_id, :customer_id ], primary_key: [ :company_id, :id ], name: "fk_container_balances_customer_company"
    add_foreign_key :customer_container_balances, :returnable_container_types, column: [ :company_id, :returnable_container_type_id ], primary_key: [ :company_id, :id ], name: "fk_container_balances_type_company"
    add_check_constraint :customer_container_balances, "quantity >= 0", name: "container_balances_nonnegative"

    add_column :water_container_movements, :returnable_container_type_id, :bigint
    change_column_null :water_container_movements, :size_liters, true
    remove_check_constraint :water_container_movements, name: "water_movements_valid_balance"
    add_check_constraint :water_container_movements, "(size_liters IN (12, 20) OR (size_liters IS NULL AND returnable_container_type_id IS NOT NULL)) AND balance_before >= 0 AND balance_after >= 0 AND balance_after = balance_before + delta", name: "water_movements_valid_balance"
    add_foreign_key :water_container_movements, :returnable_container_types, column: [ :company_id, :returnable_container_type_id ], primary_key: [ :company_id, :id ], name: "fk_water_movements_type_company"
    add_index :water_container_movements, [ :company_id, :customer_id, :returnable_container_type_id, :id ], name: "index_water_movements_customer_type"
    add_index :water_container_movements, [ :sync_operation_id, :returnable_container_type_id ], unique: true,
      where: "sync_operation_id IS NOT NULL AND returnable_container_type_id IS NOT NULL", name: "index_water_movements_operation_type"

    add_column :stop_product_lines, :returnable_container_type_id, :bigint
    add_column :stop_product_lines, :containers_per_unit, :integer
    add_column :stop_product_lines, :container_snapshot_known, :boolean, null: false, default: false
    add_foreign_key :stop_product_lines, :returnable_container_types, column: [ :company_id, :returnable_container_type_id ], primary_key: [ :company_id, :id ], name: "fk_stop_lines_container_type_company"
    add_check_constraint :stop_product_lines, "(NOT container_snapshot_known) OR (returnable_container_type_id IS NULL AND containers_per_unit IS NULL) OR (returnable_container_type_id IS NOT NULL AND containers_per_unit > 0)", name: "stop_lines_valid_container_snapshot"

    [ 20, 12 ].each do |size|
      execute <<~SQL
        INSERT INTO customer_container_balances (company_id, customer_id, returnable_container_type_id, quantity, opening_known, created_at, updated_at)
        SELECT customers.company_id, customers.id, types.id, customers.water_balance_#{size}l, customers.water_balance_#{size}l_known, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP
        FROM customers JOIN companies ON companies.id = customers.company_id AND companies.business_type = 'water_delivery'
        JOIN returnable_container_types types ON types.company_id = customers.company_id AND types.historical_key = 'water_#{size}l'
        ON CONFLICT (company_id, customer_id, returnable_container_type_id) DO NOTHING
      SQL
      execute <<~SQL
        UPDATE water_container_movements movements SET returnable_container_type_id = types.id
        FROM returnable_container_types types JOIN companies ON companies.id = types.company_id AND companies.business_type = 'water_delivery'
        WHERE movements.company_id = types.company_id AND movements.size_liters = #{size} AND types.historical_key = 'water_#{size}l'
          AND movements.returnable_container_type_id IS NULL
      SQL
      execute <<~SQL
        UPDATE stop_product_lines lines SET returnable_container_type_id = types.id, containers_per_unit = 1, container_snapshot_known = TRUE
        FROM products JOIN returnable_container_types types ON types.company_id = products.company_id AND types.historical_key = 'water_#{size}l'
        WHERE lines.product_id = products.id AND lines.company_id = products.company_id AND products.historical_key = 'water_#{size}l'
      SQL
    end
  end

  def down
    remove_check_constraint :stop_product_lines, name: "stop_lines_valid_container_snapshot"
    remove_foreign_key :stop_product_lines, name: "fk_stop_lines_container_type_company"
    remove_column :stop_product_lines, :container_snapshot_known
    remove_column :stop_product_lines, :containers_per_unit
    remove_column :stop_product_lines, :returnable_container_type_id
    raise ActiveRecord::IrreversibleMigration, "Existen movimientos de envases adicionales" if select_value("SELECT EXISTS(SELECT 1 FROM water_container_movements WHERE size_liters IS NULL)")
    remove_index :water_container_movements, name: "index_water_movements_operation_type"
    remove_index :water_container_movements, name: "index_water_movements_customer_type"
    remove_foreign_key :water_container_movements, name: "fk_water_movements_type_company"
    remove_check_constraint :water_container_movements, name: "water_movements_valid_balance"
    remove_column :water_container_movements, :returnable_container_type_id
    change_column_null :water_container_movements, :size_liters, false
    add_check_constraint :water_container_movements, "size_liters IN (12, 20) AND balance_after >= 0 AND balance_after = balance_before + delta", name: "water_movements_valid_balance"
    drop_table :customer_container_balances
    remove_check_constraint :products, name: "products_positive_container_factor"
    remove_column :products, :containers_per_unit
  end
end
