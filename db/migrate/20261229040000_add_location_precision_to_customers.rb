class AddLocationPrecisionToCustomers < ActiveRecord::Migration[8.1]
  def change
    add_column :customers, :location_precision, :string
  end
end
