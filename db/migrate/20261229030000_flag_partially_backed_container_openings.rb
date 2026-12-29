class FlagPartiallyBackedContainerOpenings < ActiveRecord::Migration[8.1]
  def up
    execute <<~SQL
      UPDATE customer_container_balances balance
      SET opening_known = FALSE, needs_review = TRUE, historical_unverified = TRUE, updated_at = NOW()
      WHERE balance.opening_known = TRUE
        AND NOT EXISTS (
          SELECT 1 FROM water_container_movements movement
          WHERE movement.company_id = balance.company_id AND movement.customer_id = balance.customer_id
            AND movement.returnable_container_type_id = balance.returnable_container_type_id
            AND movement.kind IN ('initial', 'balance_correction')
        )
    SQL
  end

  def down
    raise ActiveRecord::IrreversibleMigration, "La certeza histórica requiere verificación humana."
  end
end
