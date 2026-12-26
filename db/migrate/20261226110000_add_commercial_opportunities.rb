class AddCommercialOpportunities < ActiveRecord::Migration[8.1]
  def change
    add_column :companies, :commercial_suggestions_enabled, :boolean, default: false, null: false
    add_check_constraint :companies, "NOT commercial_suggestions_enabled OR business_type = 'water_delivery'", name: "companies_commercial_suggestions_water_only"

    create_table :commercial_opportunities do |t|
      t.references :company, null: false, foreign_key: true
      t.references :customer, null: false, foreign_key: true
      t.references :product, foreign_key: true
      t.references :source_stop, foreign_key: { to_table: :stops }
      t.references :result_stop, foreign_key: { to_table: :stops }
      t.references :handled_by, foreign_key: { to_table: :users }
      t.string :key, null: false
      t.string :kind, null: false
      t.string :status, default: "pending", null: false
      t.string :source_signature, null: false
      t.text :explanation, null: false
      t.text :suggested_action, null: false
      t.jsonb :details, default: {}, null: false
      t.datetime :handled_at
      t.datetime :generated_at, null: false
      t.timestamps
    end
    add_index :commercial_opportunities, [ :company_id, :key ], unique: true
    add_index :commercial_opportunities, [ :company_id, :status, :kind ]
    add_index :commercial_opportunities, [ :company_id, :customer_id, :status ]
  end
end
