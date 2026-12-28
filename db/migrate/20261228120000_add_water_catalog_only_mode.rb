class AddWaterCatalogOnlyMode < ActiveRecord::Migration[8.1]
  def change
    add_column :companies, :water_catalog_only, :boolean, default: false, null: false
    remove_check_constraint :companies, name: "companies_valid_water_prices"
    add_check_constraint :companies, <<~SQL.squish, name: "companies_valid_water_prices"
      water_price_20l >= 0 AND water_price_12l >= 0 AND
      (business_type = 'water_delivery' AND water_enabled AND
        (water_catalog_only AND dynamic_delivery_enabled OR
          NOT water_catalog_only AND (water_20l_enabled OR water_12l_enabled) AND
          (NOT water_20l_enabled OR water_price_20l IS NOT NULL) AND
          (NOT water_12l_enabled OR water_price_12l IS NOT NULL)) OR
       business_type = 'general_delivery' AND NOT water_catalog_only AND
         (NOT water_enabled OR water_price_20l IS NOT NULL AND water_price_12l IS NOT NULL))
    SQL
    add_column :stops, :catalog_only, :boolean, default: false, null: false
    add_check_constraint :stops, "NOT catalog_only OR dynamic_delivery_required", name: "stops_catalog_only_dynamic"
    [ 20, 12 ].each do |size|
      execute <<~SQL.squish
        INSERT INTO customer_products (company_id, customer_id, product_id, usual_quantity, created_at, updated_at)
        SELECT customers.company_id, customers.id, products.id, customers.water_usual_#{size}l, NOW(), NOW()
        FROM customers
        JOIN products ON products.company_id = customers.company_id AND products.historical_key = 'water_#{size}l'
        JOIN companies ON companies.id = customers.company_id
        WHERE companies.business_type = 'water_delivery' AND customers.water_usual_#{size}l > 0
        ON CONFLICT (company_id, customer_id, product_id)
        DO UPDATE SET usual_quantity = EXCLUDED.usual_quantity, updated_at = NOW()
      SQL
    end
    execute <<~SQL.squish
      UPDATE companies
      SET water_catalog_only = TRUE, dynamic_delivery_enabled = TRUE
      WHERE business_type = 'water_delivery'
    SQL
  end
end
