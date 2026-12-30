class AddTimeWindowLockedToStops < ActiveRecord::Migration[8.1]
  def change
    add_column :stops, :time_window_locked, :boolean, default: false, null: false
  end
end
