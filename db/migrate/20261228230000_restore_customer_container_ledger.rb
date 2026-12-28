class RestoreCustomerContainerLedger < ActiveRecord::Migration[8.1]
  def up
    remove_check_constraint :customer_container_balances, name: "container_balances_nonnegative"
    remove_check_constraint :water_container_movements, name: "water_movements_valid_balance"
    add_check_constraint :water_container_movements,
      "(size_liters IN (12, 20) OR size_liters IS NULL AND returnable_container_type_id IS NOT NULL) AND balance_after = balance_before + delta",
      name: "water_movements_valid_balance"
    add_column :customer_container_balances, :needs_review, :boolean, default: false, null: false
    add_index :customer_container_balances, [ :company_id, :needs_review ], name: "index_container_balances_review"
    add_index :returnable_container_types,
      "company_id, lower(regexp_replace(btrim(name), '[[:space:]]+', ' ', 'g'))",
      unique: true, name: "index_container_types_normalized_name"
    [ 20, 12 ].each do |size|
      execute <<~SQL
        INSERT INTO customer_container_balances
          (company_id, customer_id, returnable_container_type_id, quantity, opening_known, needs_review, created_at, updated_at)
        SELECT customer.company_id, customer.id, type.id,
          customer.water_balance_#{size}l, customer.water_balance_#{size}l_known, FALSE, NOW(), NOW()
        FROM customers customer
        JOIN companies company ON company.id = customer.company_id AND company.business_type = 'water_delivery'
        JOIN returnable_container_types type ON type.company_id = customer.company_id
          AND type.historical_key = 'water_#{size}l'
        WHERE NOT EXISTS (
          SELECT 1 FROM customer_container_balances balance
          WHERE balance.company_id = customer.company_id AND balance.customer_id = customer.id
            AND balance.returnable_container_type_id = type.id
        )
      SQL
    end
  end

  def down
    raise ActiveRecord::IrreversibleMigration, "El libro puede contener cantidades negativas y aperturas confirmadas nuevas."
  end
end
