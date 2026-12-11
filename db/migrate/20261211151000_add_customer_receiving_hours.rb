class AddCustomerReceivingHours < ActiveRecord::Migration[8.1]
  def change
    add_column :customers, :usual_preferred_time, :time
    add_column :customers, :usual_window_start, :time
    add_column :customers, :usual_window_end, :time
    add_check_constraint :customers,
      "(usual_preferred_time IS NULL AND usual_window_start IS NULL AND usual_window_end IS NULL) OR (usual_preferred_time IS NOT NULL AND usual_window_start IS NULL AND usual_window_end IS NULL) OR (usual_preferred_time IS NULL AND usual_window_start IS NOT NULL AND usual_window_end IS NOT NULL AND usual_window_end > usual_window_start)",
      name: "customers_valid_receiving_hours"
  end
end
