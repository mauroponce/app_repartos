class CreateWaterAccounts < ActiveRecord::Migration[8.1]
  def change
    create_table :water_payments do |t|
      t.references :company, null: false, foreign_key: true
      t.references :customer, null: false, foreign_key: true
      t.references :stop, foreign_key: true
      t.references :sync_operation, foreign_key: true
      t.references :actor, foreign_key: { to_table: :users }
      t.references :reviewed_by, foreign_key: { to_table: :users }
      t.decimal :amount, precision: 12, scale: 2, null: false
      t.string :method, null: false
      t.string :status, null: false
      t.string :source, null: false
      t.string :reference
      t.text :review_reason
      t.datetime :received_at, null: false
      t.datetime :reviewed_at
      t.timestamps
    end
    add_check_constraint :water_payments, "amount > 0", name: "water_payments_positive_amount"
    add_check_constraint :water_payments, "method IN ('cash', 'transfer')", name: "water_payments_valid_method"
    add_check_constraint :water_payments, "status IN ('pending', 'confirmed', 'rejected')", name: "water_payments_valid_status"
    add_check_constraint :water_payments, "source IN ('driver', 'office')", name: "water_payments_valid_source"
    add_index :water_payments, [ :sync_operation_id, :method ], unique: true,
      where: "sync_operation_id IS NOT NULL", name: "index_water_payments_on_operation_method"

    create_table :water_account_entries do |t|
      t.references :company, null: false, foreign_key: true
      t.references :customer, null: false, foreign_key: true
      t.references :stop, foreign_key: true
      t.references :payment, foreign_key: { to_table: :water_payments }
      t.references :actor, foreign_key: { to_table: :users }
      t.decimal :amount, precision: 12, scale: 2, null: false
      t.string :kind, null: false
      t.text :reason
      t.timestamps
    end
    add_check_constraint :water_account_entries, "amount <> 0", name: "water_account_entries_nonzero_amount"
    add_check_constraint :water_account_entries,
      "kind IN ('opening', 'sale', 'payment', 'adjustment', 'reversal')",
      name: "water_account_entries_valid_kind"
    add_index :water_account_entries, :stop_id, unique: true,
      where: "kind = 'sale'", name: "index_water_account_entries_on_sale_stop"
    add_index :water_account_entries, :payment_id, unique: true,
      where: "payment_id IS NOT NULL", name: "index_water_account_entries_on_payment"
    add_index :water_account_entries, [ :company_id, :customer_id, :id ], name: "index_water_account_entries_on_customer_order"
  end
end
