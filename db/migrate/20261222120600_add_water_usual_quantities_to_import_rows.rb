class AddWaterUsualQuantitiesToImportRows < ActiveRecord::Migration[8.1]
  def change
    add_column :customer_import_rows, :water_usual_20l, :integer
    add_column :customer_import_rows, :water_usual_12l, :integer
    add_check_constraint :customer_import_rows,
      "(water_usual_20l IS NULL OR water_usual_20l >= 0) AND (water_usual_12l IS NULL OR water_usual_12l >= 0)",
      name: "customer_import_rows_valid_water_usual"
  end
end
