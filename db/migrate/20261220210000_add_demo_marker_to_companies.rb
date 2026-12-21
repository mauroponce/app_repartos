class AddDemoMarkerToCompanies < ActiveRecord::Migration[8.1]
  def change
    add_column :companies, :demo, :boolean, default: false, null: false
    add_index :companies, :demo, unique: true, where: "demo = TRUE", name: "index_companies_on_single_demo"
  end
end
