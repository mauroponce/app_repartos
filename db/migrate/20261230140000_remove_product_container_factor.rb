class RemoveProductContainerFactor < ActiveRecord::Migration[8.1]
  def up
    remove_check_constraint :products, name: "products_positive_container_factor"
    remove_column :products, :containers_per_unit
  end

  def down
    add_column :products, :containers_per_unit, :integer, default: 1, null: false
    add_check_constraint :products, "containers_per_unit > 0", name: "products_positive_container_factor"
  end
end
