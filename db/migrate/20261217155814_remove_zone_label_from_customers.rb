class RemoveZoneLabelFromCustomers < ActiveRecord::Migration[8.1]
  def change
    remove_column :customers, :zone_label, :string
  end
end
