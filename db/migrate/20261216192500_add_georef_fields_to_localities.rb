class AddGeorefFieldsToLocalities < ActiveRecord::Migration[8.1]
  def change
    add_column :localities, :georef_id, :string
    add_column :localities, :department_name, :string
    add_column :localities, :name_ambiguous, :boolean, null: false, default: false

    add_index :localities, :georef_id, unique: true

    # Georef tiene nombres repetidos dentro de una provincia (ej. "Gerli" en Avellaneda y Lanús)
    remove_index :localities, [ :province_name, :normalized_name ], unique: true
    add_index :localities, [ :province_name, :normalized_name ]
  end
end
