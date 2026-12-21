class CreateDeliveryAttempts < ActiveRecord::Migration[8.1]
  def up
    create_table :delivery_attempts do |t|
      t.references :company, null: false, foreign_key: true
      t.references :delivery, null: false, foreign_key: true
      t.references :stop, null: false, foreign_key: true
      t.timestamps
      t.index [ :delivery_id, :stop_id ], unique: true
      t.index [ :company_id, :stop_id ]
    end

    execute <<~SQL
      INSERT INTO delivery_attempts (company_id, delivery_id, stop_id, created_at, updated_at)
      SELECT company_id, id, stop_id, created_at, updated_at FROM deliveries
    SQL
  end

  def down
    drop_table :delivery_attempts
  end
end
