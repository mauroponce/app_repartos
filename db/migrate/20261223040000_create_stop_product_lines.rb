class CreateStopProductLines < ActiveRecord::Migration[8.1]
  def up
    add_index :stops, [ :company_id, :id ], unique: true
    create_table :stop_product_lines do |t|
      t.references :company, null: false, foreign_key: true
      t.bigint :stop_id, null: false
      t.bigint :product_id, null: false
      t.string :product_name, null: false
      t.string :sale_unit, null: false
      t.integer :planned_quantity, null: false, default: 0
      t.integer :delivered_quantity, null: false, default: 0
      t.integer :pending_quantity, null: false, default: 0
      t.decimal :unit_price, precision: 12, scale: 2
      t.boolean :operational, null: false, default: false
      t.timestamps
    end
    add_index :stop_product_lines, [ :company_id, :stop_id, :product_id ], unique: true, name: "index_stop_product_lines_unique"
    add_index :stop_product_lines, [ :company_id, :product_id ]
    add_foreign_key :stop_product_lines, :stops, column: [ :company_id, :stop_id ], primary_key: [ :company_id, :id ], name: "fk_stop_product_lines_stop_company"
    add_foreign_key :stop_product_lines, :products, column: [ :company_id, :product_id ], primary_key: [ :company_id, :id ], name: "fk_stop_product_lines_product_company"
    add_check_constraint :stop_product_lines, "length(trim(product_name)) > 0", name: "stop_product_lines_name_present"
    add_check_constraint :stop_product_lines, "sale_unit IN ('unit', 'pack', 'crate')", name: "stop_product_lines_valid_unit"
    add_check_constraint :stop_product_lines, "planned_quantity >= 0 AND delivered_quantity >= 0 AND pending_quantity >= 0", name: "stop_product_lines_nonnegative_quantities"
    add_check_constraint :stop_product_lines, "unit_price IS NULL OR unit_price >= 0", name: "stop_product_lines_nonnegative_price"
    add_check_constraint :stop_product_lines, "operational OR (delivered_quantity = 0 AND pending_quantity = 0)", name: "stop_product_lines_prepared_not_delivered"

    [ 20, 12 ].each do |size|
      execute <<~SQL
        INSERT INTO stop_product_lines (company_id, stop_id, product_id, product_name, sale_unit,
          planned_quantity, delivered_quantity, pending_quantity, unit_price, operational, created_at, updated_at)
        SELECT stops.company_id, stops.id, products.id, 'Bidón de agua de #{size} L', 'unit',
          stops.water_planned_#{size}l, stops.water_delivered_#{size}l, stops.water_pending_#{size}l_count,
          stops.water_unit_price_#{size}l, TRUE, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP
        FROM stops JOIN companies ON companies.id = stops.company_id AND companies.business_type = 'water_delivery'
        JOIN products ON products.company_id = stops.company_id AND products.historical_key = 'water_#{size}l'
        WHERE stops.water_planned_#{size}l > 0 OR stops.water_delivered_#{size}l > 0 OR
          stops.water_pending_#{size}l_count > 0 OR stops.water_unit_price_#{size}l IS NOT NULL
        ON CONFLICT (company_id, stop_id, product_id) DO NOTHING
      SQL
    end
  end

  def down
    drop_table :stop_product_lines
    remove_index :stops, column: [ :company_id, :id ]
  end
end
