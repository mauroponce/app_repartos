class AddExternalCodesToCustomers < ActiveRecord::Migration[8.1]
  def change
    add_column :customers, :external_code, :string
    add_column :customer_import_rows, :normalized_external_code, :string
    add_index :customers, [ :company_id, :external_code ], unique: true,
      where: "external_code IS NOT NULL", name: "index_customers_on_company_and_external_code"
  end
end
