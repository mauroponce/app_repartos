class CreateProductCatalog < ActiveRecord::Migration[8.1]
  def up
    create_table :returnable_container_types do |t|
      t.references :company, null: false, foreign_key: true
      t.string :name, null: false
      t.string :historical_key
      t.timestamps
    end
    add_index :returnable_container_types, [ :company_id, :id ], unique: true
    add_index :returnable_container_types, [ :company_id, :historical_key ], unique: true
    add_check_constraint :returnable_container_types, "length(trim(name)) > 0", name: "container_types_name_present"
    add_check_constraint :returnable_container_types, "historical_key IS NULL OR historical_key IN ('water_20l', 'water_12l')", name: "container_types_valid_historical_key"

    create_table :products do |t|
      t.references :company, null: false, foreign_key: true
      t.bigint :returnable_container_type_id
      t.string :name, null: false
      t.decimal :price, precision: 12, scale: 2
      t.string :sale_unit, null: false, default: "unit"
      t.boolean :active, null: false, default: true
      t.integer :position, null: false, default: 0
      t.string :historical_key
      t.timestamps
    end
    add_index :products, [ :company_id, :historical_key ], unique: true
    add_index :products, [ :company_id, :position ]
    add_index :products, [ :company_id, :returnable_container_type_id ], name: "index_products_on_company_and_container_type"
    add_foreign_key :products, :returnable_container_types, column: [ :company_id, :returnable_container_type_id ], primary_key: [ :company_id, :id ], name: "fk_products_container_type_company"
    add_check_constraint :products, "length(trim(name)) > 0", name: "products_name_present"
    add_check_constraint :products, "price IS NULL OR price >= 0", name: "products_nonnegative_price"
    add_check_constraint :products, "sale_unit IN ('unit', 'pack', 'crate')", name: "products_valid_sale_unit"
    add_check_constraint :products, "position >= 0", name: "products_nonnegative_position"
    add_check_constraint :products, "historical_key IS NULL OR historical_key IN ('water_20l', 'water_12l')", name: "products_valid_historical_key"

    [ 20, 12 ].each_with_index do |size, position|
      execute <<~SQL
        INSERT INTO returnable_container_types (company_id, name, historical_key, created_at, updated_at)
        SELECT id, 'Bidón de #{size} L', 'water_#{size}l', CURRENT_TIMESTAMP, CURRENT_TIMESTAMP
        FROM companies WHERE business_type = 'water_delivery'
        ON CONFLICT (company_id, historical_key) DO NOTHING
      SQL
      execute <<~SQL
        INSERT INTO products (company_id, returnable_container_type_id, name, price, sale_unit, active, position, historical_key, created_at, updated_at)
        SELECT companies.id, containers.id, 'Bidón de agua de #{size} L', companies.water_price_#{size}l,
               'unit', companies.water_#{size}l_enabled, #{position}, 'water_#{size}l', CURRENT_TIMESTAMP, CURRENT_TIMESTAMP
        FROM companies JOIN returnable_container_types containers ON containers.company_id = companies.id AND containers.historical_key = 'water_#{size}l'
        WHERE companies.business_type = 'water_delivery'
        ON CONFLICT (company_id, historical_key) DO NOTHING
      SQL
    end
  end

  def down
    drop_table :products
    drop_table :returnable_container_types
  end
end
