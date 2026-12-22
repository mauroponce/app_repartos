class AddWaterOpeningAmounts < ActiveRecord::Migration[8.1]
  def change
    add_column :customer_import_rows, :water_opening_debt, :decimal, precision: 12, scale: 2
    add_column :customer_import_rows, :water_opening_credit, :decimal, precision: 12, scale: 2
    add_column :customers, :water_account_opening_known, :boolean, default: false, null: false
    add_check_constraint :customer_import_rows,
      "(water_opening_debt IS NULL OR water_opening_debt >= 0) AND " \
      "(water_opening_credit IS NULL OR water_opening_credit >= 0) AND " \
      "(COALESCE(water_opening_debt, 0) = 0 OR COALESCE(water_opening_credit, 0) = 0)",
      name: "customer_import_rows_valid_water_opening"
    add_index :water_account_entries, :customer_id, unique: true,
      where: "kind = 'opening'", name: "index_water_account_entries_on_opening_customer"
  end
end
