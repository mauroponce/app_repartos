class AddWaterContainerOpeningKnownToCustomers < ActiveRecord::Migration[8.1]
  def change
    add_column :customers, :water_balance_20l_known, :boolean, default: true, null: false
    add_column :customers, :water_balance_12l_known, :boolean, default: true, null: false
  end
end
