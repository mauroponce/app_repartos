class AddDeletedAtToProducts < ActiveRecord::Migration[8.1]
  def change
    add_column :products, :deleted_at, :datetime
    add_index :products, [ :company_id, :deleted_at ]
  end
end
