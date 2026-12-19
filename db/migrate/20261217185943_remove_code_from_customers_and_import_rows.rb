class RemoveCodeFromCustomersAndImportRows < ActiveRecord::Migration[8.1]
  def change
    remove_index :customers, name: "index_customers_on_company_id_and_code", column: %i[company_id code], unique: true, where: "(code IS NOT NULL)", if_exists: true
    remove_column :customers, :code, :string, limit: 60
    remove_column :customer_import_rows, :normalized_code, :string
  end
end
