class AddDepotLocationProvenanceToCompanies < ActiveRecord::Migration[8.1]
  def change
    add_column :companies, :depot_location_manually_confirmed, :boolean, default: false, null: false
    reversible do |direction|
      direction.up do
        execute "UPDATE companies SET depot_location_manually_confirmed = TRUE WHERE depot_location_confirmed = TRUE AND depot_latitude IS NOT NULL AND depot_longitude IS NOT NULL"
      end
    end
    add_check_constraint :companies,
      "NOT depot_location_manually_confirmed OR (depot_location_confirmed AND depot_latitude IS NOT NULL AND depot_longitude IS NOT NULL)",
      name: "companies_manual_depot_location_integrity"
  end
end
