class RemoveSlugFromCompanies < ActiveRecord::Migration[8.1]
  def up
    remove_index :companies, :slug
    remove_column :companies, :slug
  end

  def down
    raise ActiveRecord::IrreversibleMigration, "Los slugs anteriores no pueden recuperarse"
  end
end
