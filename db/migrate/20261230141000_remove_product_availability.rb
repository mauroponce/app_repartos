class RemoveProductAvailability < ActiveRecord::Migration[8.1]
  def up
    remove_column :products, :active
    remove_column :products, :retired_at
  end

  def down
    add_column :products, :active, :boolean, default: true, null: false
    add_column :products, :retired_at, :datetime
  end
end
