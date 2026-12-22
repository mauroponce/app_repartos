class AddCompanyBusinessType < ActiveRecord::Migration[8.1]
  def change
    add_column :companies, :business_type, :string, default: "general_delivery", null: false
    add_column :companies, :water_20l_enabled, :boolean, default: true, null: false
    add_column :companies, :water_12l_enabled, :boolean, default: true, null: false
    add_check_constraint :companies,
      "business_type IN ('general_delivery', 'water_delivery')",
      name: "companies_valid_business_type"
    remove_check_constraint :companies, name: "companies_valid_water_prices"
    add_check_constraint :companies,
      "water_price_20l >= 0 AND water_price_12l >= 0 AND " \
      "(business_type = 'water_delivery' AND water_enabled AND (water_20l_enabled OR water_12l_enabled) " \
      "AND (NOT water_20l_enabled OR water_price_20l IS NOT NULL) " \
      "AND (NOT water_12l_enabled OR water_price_12l IS NOT NULL) " \
      "OR business_type = 'general_delivery' AND " \
      "(NOT water_enabled OR (water_price_20l IS NOT NULL AND water_price_12l IS NOT NULL)))",
      name: "companies_valid_water_prices"
  end
end
