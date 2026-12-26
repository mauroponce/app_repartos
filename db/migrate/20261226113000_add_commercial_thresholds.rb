class AddCommercialThresholds < ActiveRecord::Migration[8.1]
  def change
    add_column :companies, :commercial_min_purchases, :integer, default: 4, null: false
    add_column :companies, :commercial_delay_multiplier, :decimal, precision: 2, scale: 1, default: 1.5, null: false
    add_check_constraint :companies, "commercial_min_purchases BETWEEN 4 AND 8", name: "companies_commercial_min_purchases_valid"
    add_check_constraint :companies, "commercial_delay_multiplier BETWEEN 1.3 AND 2.5", name: "companies_commercial_delay_multiplier_valid"
  end
end
