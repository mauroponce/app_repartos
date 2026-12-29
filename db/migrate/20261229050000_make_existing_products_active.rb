class MakeExistingProductsActive < ActiveRecord::Migration[8.1]
  def up
    execute "UPDATE products SET active = TRUE WHERE active = FALSE"
    execute <<~SQL
      UPDATE companies
      SET water_20l_enabled = water_price_20l IS NOT NULL,
          water_12l_enabled = water_price_12l IS NOT NULL
      WHERE business_type = 'water_delivery' AND water_catalog_only = FALSE
    SQL
    add_check_constraint :products, "active = TRUE", name: "products_always_active"
  end

  def down
    remove_check_constraint :products, name: "products_always_active"
  end
end
