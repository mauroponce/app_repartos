class AddCreationKeyToStops < ActiveRecord::Migration[8.1]
  def change
    add_column :stops, :creation_key, :uuid
    add_index :stops, [ :company_id, :creation_key ], unique: true, where: "creation_key IS NOT NULL"
  end
end
