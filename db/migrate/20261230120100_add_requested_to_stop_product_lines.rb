class AddRequestedToStopProductLines < ActiveRecord::Migration[8.1]
  def change
    add_column :stop_product_lines, :requested, :boolean, default: false, null: false
  end
end
