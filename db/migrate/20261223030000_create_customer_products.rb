class CreateCustomerProducts < ActiveRecord::Migration[8.1]
  def up
    add_index :customers, [ :company_id, :id ], unique: true
    add_index :products, [ :company_id, :id ], unique: true
    create_table :customer_products do |t|
      t.references :company, null: false, foreign_key: true
      t.bigint :customer_id, null: false
      t.bigint :product_id, null: false
      t.integer :usual_quantity
      t.decimal :special_price, precision: 12, scale: 2
      t.timestamps
    end
    add_index :customer_products, [ :company_id, :customer_id, :product_id ], unique: true, name: "index_customer_products_unique"
    add_index :customer_products, [ :company_id, :product_id ]
    add_foreign_key :customer_products, :customers, column: [ :company_id, :customer_id ], primary_key: [ :company_id, :id ], name: "fk_customer_products_customer_company"
    add_foreign_key :customer_products, :products, column: [ :company_id, :product_id ], primary_key: [ :company_id, :id ], name: "fk_customer_products_product_company"
    add_check_constraint :customer_products, "usual_quantity IS NULL OR usual_quantity >= 0", name: "customer_products_nonnegative_quantity"
    add_check_constraint :customer_products, "special_price IS NULL OR special_price >= 0", name: "customer_products_nonnegative_price"
    add_check_constraint :customer_products, "usual_quantity IS NOT NULL OR special_price IS NOT NULL", name: "customer_products_not_empty"

    [ 20, 12 ].each do |size|
      execute <<~SQL
        INSERT INTO customer_products (company_id, customer_id, product_id, usual_quantity, created_at, updated_at)
        SELECT customers.company_id, customers.id, products.id, customers.water_usual_#{size}l, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP
        FROM customers JOIN companies ON companies.id = customers.company_id AND companies.business_type = 'water_delivery'
        JOIN products ON products.company_id = customers.company_id AND products.historical_key = 'water_#{size}l'
        WHERE customers.water_usual_#{size}l > 0
        ON CONFLICT (company_id, customer_id, product_id) DO NOTHING
      SQL
    end
  end

  def down
    drop_table :customer_products
    remove_index :products, column: [ :company_id, :id ]
    remove_index :customers, column: [ :company_id, :id ]
  end
end
