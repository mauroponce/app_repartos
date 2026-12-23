class AddExternalCodesToWaterCatalog < ActiveRecord::Migration[8.1]
  def change
    add_column :products, :external_code, :string
    add_column :returnable_container_types, :external_code, :string
    add_index :products, [ :company_id, :external_code ], unique: true, where: "external_code IS NOT NULL", name: "index_products_on_company_and_external_code"
    add_index :returnable_container_types, [ :company_id, :external_code ], unique: true, where: "external_code IS NOT NULL", name: "index_container_types_on_company_and_external_code"
  end
end
