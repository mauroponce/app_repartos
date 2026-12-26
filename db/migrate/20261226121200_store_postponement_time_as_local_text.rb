class StorePostponementTimeAsLocalText < ActiveRecord::Migration[8.1]
  def change
    remove_column :stops, :postponement_time, :time
    add_column :stops, :postponement_time, :string
  end
end
