class AllowRetiredProducts < ActiveRecord::Migration[8.1]
  def change
    remove_check_constraint :products, name: "products_always_active"
    add_column :products, :retired_at, :datetime
  end
end
