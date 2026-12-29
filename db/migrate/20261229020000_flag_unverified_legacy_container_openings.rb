class FlagUnverifiedLegacyContainerOpenings < ActiveRecord::Migration[8.1]
  def up
    add_column :customer_container_balances, :historical_unverified, :boolean, default: false, null: false
    backfill
  end

  def backfill
    execute <<~SQL
      UPDATE customer_container_balances balance
      SET opening_known = FALSE, needs_review = TRUE, historical_unverified = TRUE, updated_at = NOW()
      FROM returnable_container_types type, customers customer
      WHERE type.id = balance.returnable_container_type_id AND type.company_id = balance.company_id
        AND type.historical_key IN ('water_20l', 'water_12l')
        AND customer.id = balance.customer_id AND customer.company_id = balance.company_id
        AND balance.opening_known = TRUE
        AND NOT EXISTS (
          SELECT 1 FROM water_container_movements movement
          WHERE movement.company_id = balance.company_id AND movement.customer_id = balance.customer_id
            AND movement.returnable_container_type_id = balance.returnable_container_type_id
        )
    SQL
  end

  def down
    raise ActiveRecord::IrreversibleMigration, "La certeza histórica no se puede reconstruir sin una verificación humana."
  end
end
